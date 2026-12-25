import { spawn } from "node:child_process";
import { createHash, generateKeyPairSync } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import Stripe from "stripe";
import {
  LIFETIME_UNTIL,
  listen,
  licenseFor,
  saveLicense,
  signRamp,
  stripeApiVersion,
  useClockForTests,
} from "./app.js";
import {
  checkoutSessionObject,
  eventObject,
} from "./fixtures/stripe.js";

const repo = dirname(dirname(fileURLToPath(import.meta.url)));
const storeDir = mkdtempSync(join(tmpdir(), "nsstore-"));
process.env.WARMTH_LICENSE_STORE = join(storeDir, "licenses.json");

// Finding 14: a throwaway key, never ~/.nightshift/license.pem. The client
// under test is the test-key build (make warmth-testkey), which takes
// the public half from WARMTH_TEST_PUBLIC_KEY; release builds ignore it.
const { publicKey, privateKey } = generateKeyPairSync("ed25519");
process.env.WARMTH_LICENSE_KEY = join(storeDir, "throwaway.pem");
writeFileSync(
  process.env.WARMTH_LICENSE_KEY,
  privateKey.export({ type: "pkcs8", format: "pem" }),
  { mode: 0o600 },
);
process.env.WARMTH_TEST_PUBLIC_KEY = publicKey
  .export({ type: "spki", format: "der" })
  .subarray(-32)
  .toString("hex");
const client = process.env.WARMTH_PROVE_BIN || join(repo, "warmth-testkey");

const secret = "whsec_nightshift_prove";
process.env.STRIPE_WEBHOOK_SECRET = secret;
delete process.env.STRIPE_SECRET_KEY;
delete process.env.STRIPE_PRICE_ID;

const stripe = new Stripe("sk_test_local", { apiVersion: stripeApiVersion });
const installId = "11111111-1111-4111-8111-111111111111";
const keptStore = process.env.WARMTH_LICENSE_STORE;
const freshDir = mkdtempSync(join(tmpdir(), "nslock-"));
process.env.WARMTH_LICENSE_STORE = join(freshDir, "missing", "licenses.json");
const fresh = saveLicense(installId, {
  active: true,
  token: signRamp(installId, "2099-01-01"),
  until: "2099-01-01",
});
if (!fresh || fresh.until !== "2099-01-01" || licenseFor(installId) == null) {
  throw new Error("fresh license store was not created");
}
process.env.WARMTH_LICENSE_STORE = keptStore;

// The buying Mac's install secret: checkout stores its hash in metadata,
// and every license fetch presents it.
const macSecret = "a".repeat(64);
const macHash = createHash("sha256").update(macSecret).digest("hex");

// Stripe objects are built from the sandbox captures (fixtures/stripe.js).
function paymentEvent(id, sessionId, paymentIntent, forInstall = installId) {
  return eventObject(
    id,
    "checkout.session.completed",
    checkoutSessionObject(sessionId, {
      mode: "payment",
      status: "complete",
      payment_status: "paid",
      client_reference_id: forInstall,
      subscription: null,
      payment_intent: paymentIntent,
      customer: "cus_prove",
      metadata: { install_id: forInstall, secret_hash: macHash },
    }),
  );
}

async function post(port, body) {
  const payload = JSON.stringify(body);
  const header = stripe.webhooks.generateTestHeaderString({
    payload,
    secret,
  });
  const response = await fetch(`http://127.0.0.1:${port}/webhook`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "Stripe-Signature": header,
    },
    body: payload,
  });
  if (!response.ok) {
    throw new Error(`webhook ${response.status} ${await response.text()}`);
  }
}

// POST /license as the Mac makes it; there is no GET.
function fetchLicense(port, id = installId, presented = macSecret) {
  return fetch(`http://127.0.0.1:${port}/license`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Warmth-Secret": presented },
    body: JSON.stringify({ install_id: id }),
  });
}

async function tokenFor(port) {
  const response = await fetchLicense(port);
  if (response.status !== 200) {
    throw new Error(`license ${response.status}`);
  }
  return response.json();
}

// Installs token in a fresh home whose install ID is id, as the Mac that
// bought it would have.
function install(token, id = installId) {
  const home = mkdtempSync(join(tmpdir(), "nightshift-license-"));
  const support = join(home, "Library", "Application Support", "warmth");
  mkdirSync(support, { recursive: true, mode: 0o700 });
  writeFileSync(join(support, "install-id"), `${id}\n`, { mode: 0o600 });
  const child = spawn(client, ["license", token], {
    cwd: repo,
    env: { ...process.env, HOME: home, CFFIXED_USER_HOME: home },
  });
  let out = "";
  let err = "";
  child.stdout.on("data", (chunk) => {
    out += chunk;
  });
  child.stderr.on("data", (chunk) => {
    err += chunk;
  });
  return new Promise((resolve, reject) => {
    child.on("close", (code) => {
      if (code !== 0) {
        reject(new Error(err || out || `exit ${code}`));
        return;
      }
      resolve(out.trim());
    });
  });
}

const server = listen(0);
await new Promise((resolve) => server.on("listening", resolve));
const port = server.address().port;

await post(port, paymentEvent("evt_buy_1", "cs_buy_1", "pi_buy_1"));
const first = await tokenFor(port);
const firstText = await install(first.token);
if (first.until !== LIFETIME_UNTIL || firstText !== `Ramp is unlocked through ${LIFETIME_UNTIL}`) {
  throw new Error(`first license ${first.until} ${firstText}`);
}

const elsewhere = await install(first.token, "99999999-9999-4999-8999-999999999999").then(
  () => "accepted",
  (error) => error.message.trim(),
);
if (elsewhere !== "that license was rejected") {
  throw new Error(`token on another install: ${elsewhere}`);
}

server.close();

const returnId = "22222222-2222-4222-8222-222222222222";
const mockStripe = {
  webhooks: stripe.webhooks,
  checkout: {
    sessions: {
      retrieve: async (id) =>
        checkoutSessionObject(id, {
          mode: "payment",
          status: "complete",
          payment_status: id === "cs_unpaid" ? "unpaid" : "paid",
          client_reference_id: returnId,
          subscription: null,
          payment_intent: id === "cs_unpaid" ? null : "pi_return",
          customer: "cus_return",
          metadata: { install_id: returnId, secret_hash: macHash },
        }),
      create: async () => ({
        id: "cs_expired_recheckout",
        url: "https://checkout.stripe.com/c/pay/cs_expired_recheckout",
      }),
    },
  },
};

const checkoutServer = listen(0, mockStripe);
await new Promise((resolve) => checkoutServer.on("listening", resolve));
const checkoutPort = checkoutServer.address().port;

const unpaid = await fetch(
  `http://127.0.0.1:${checkoutPort}/success?session_id=cs_unpaid`,
  { redirect: "manual" },
);
if (unpaid.status !== 402) {
  throw new Error(`unpaid checkout ${unpaid.status} ${await unpaid.text()}`);
}
await post(
  checkoutPort,
  eventObject(
    "evt_unpaid_session",
    "checkout.session.completed",
    checkoutSessionObject("cs_unpaid", {
      mode: "payment",
      payment_status: "unpaid",
      status: "complete",
      client_reference_id: returnId,
      subscription: null,
    }),
  ),
);
const unpaidLicense = await fetchLicense(checkoutPort, returnId);
if (unpaidLicense.status !== 204) {
  throw new Error(`unpaid license ${unpaidLicense.status}`);
}

const returned = await fetch(
  `http://127.0.0.1:${checkoutPort}/success?session_id=cs_return`,
  { redirect: "manual" },
);
const location = returned.headers.get("location") || "";
const prefix = "warmth://license?token=";
if (returned.status !== 302 || !location.startsWith(prefix)) {
  throw new Error(`checkout return ${returned.status} ${location}`);
}
const returnText = await install(decodeURIComponent(location.slice(prefix.length)), returnId);
if (returnText !== `Ramp is unlocked through ${LIFETIME_UNTIL}`) {
  throw new Error(`checkout return license ${returnText}`);
}

const account = await fetch(`http://127.0.0.1:${checkoutPort}/account`);
const accountText = await account.text();
if (account.status !== 200 || accountText !== "You can close this window.") {
  throw new Error(`account page ${account.status} ${accountText}`);
}

const expiredStore = join(storeDir, "expired.json");
process.env.WARMTH_LICENSE_STORE = expiredStore;
saveLicense(installId, {
  active: true,
  token: "expired-token",
  until: "2020-01-01",
  secret_hash: macHash,
});
if (licenseFor(installId) != null) {
  throw new Error("expired license still counts");
}
const expiredLicense = await fetchLicense(checkoutPort);
if (expiredLicense.status !== 204) {
  throw new Error(`expired license ${expiredLicense.status}`);
}
const keptPriceId = process.env.STRIPE_PRICE_ID;
process.env.STRIPE_PRICE_ID = "price_test_prove";
let expiredCheckout;
try {
  expiredCheckout = await fetch(`http://127.0.0.1:${checkoutPort}/checkout`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Warmth-Secret": macSecret },
    body: JSON.stringify({ install_id: installId }),
  });
} finally {
  if (keptPriceId === undefined) {
    delete process.env.STRIPE_PRICE_ID;
  } else {
    process.env.STRIPE_PRICE_ID = keptPriceId;
  }
}
const expiredCheckoutBody = await expiredCheckout.json();
if (
  expiredCheckout.status !== 200 ||
  typeof expiredCheckoutBody?.url !== "string" ||
  !expiredCheckoutBody.url.startsWith("https://checkout.stripe.com/")
) {
  throw new Error(
    `expired checkout ${expiredCheckout.status} ${JSON.stringify(expiredCheckoutBody)}`,
  );
}
process.env.WARMTH_LICENSE_STORE = keptStore;

const corrupt = join(storeDir, "corrupt.json");
writeFileSync(corrupt, "{");
process.env.WARMTH_LICENSE_STORE = corrupt;
const corruptLicense = await fetchLicense(checkoutPort);
const corruptText = await corruptLicense.text();
if (
  corruptLicense.status !== 503 ||
  !corruptText.includes("service unavailable") ||
  readFileSync(corrupt, "utf8") !== "{"
) {
  throw new Error(`corrupt store ${corruptLicense.status} ${corruptText}`);
}

checkoutServer.close();

// Review v2: the client never follows a redirect from the license server,
// so the X-Warmth-Secret header can't be forwarded to another host.
// `nightshift license secret` POSTs /license with the secret; the server
// answers with a redirect to a second listener, which must never be reached.
async function redirectRefused(status) {
  let followed = 0;
  let forwardedSecret = false;
  const elsewhere = createServer((request, response) => {
    followed += 1;
    forwardedSecret ||= request.headers["x-warmth-secret"] != null;
    response.writeHead(204);
    response.end();
  });
  elsewhere.listen(0, "127.0.0.1");
  await new Promise((resolve) => elsewhere.on("listening", resolve));
  let asked = 0;
  let presented = false;
  const redirecting = createServer((request, response) => {
    asked += 1;
    presented ||= request.headers["x-warmth-secret"] === macSecret;
    request.resume();
    response.writeHead(status, {
      Location: `http://127.0.0.1:${elsewhere.address().port}/license`,
    });
    response.end();
  });
  redirecting.listen(0, "127.0.0.1");
  await new Promise((resolve) => redirecting.on("listening", resolve));

  const home = mkdtempSync(join(tmpdir(), "nightshift-redirect-"));
  const support = join(home, "Library", "Application Support", "warmth");
  mkdirSync(support, { recursive: true, mode: 0o700 });
  writeFileSync(join(support, "install-id"), `${installId}\n`, { mode: 0o600 });
  writeFileSync(join(support, "server"), `http://127.0.0.1:${redirecting.address().port}\n`);
  const child = spawn(client, ["license", "secret"], {
    cwd: repo,
    env: { ...process.env, HOME: home, CFFIXED_USER_HOME: home },
  });
  child.stdout.resume();
  child.stderr.resume();
  child.stdin.end(`${macSecret}\n`);
  const code = await new Promise((resolve) => child.on("close", resolve));
  redirecting.close();
  elsewhere.close();
  if (asked !== 1 || !presented) {
    throw new Error(`redirect ${status}: the license server was asked ${asked} times`);
  }
  if (followed !== 0) {
    throw new Error(
      `redirect ${status} was followed${forwardedSecret ? " with the install secret" : ""}`,
    );
  }
  if (code === 0) {
    throw new Error(`redirect ${status} counted as a license`);
  }
}
for (const status of [301, 302, 303, 307, 308]) {
  await redirectRefused(status);
}

// The clock-rollback fix, end to end: this Mac's clock (now) is before the
// license's last day, the server's clock is past it, and the server has no
// license for the install (204). The signed time on that 204 must leave
// the saved license expired.
async function rollbackStaysExpired() {
  process.env.WARMTH_LICENSE_STORE = keptStore;
  const id = "44444444-4444-4444-8444-444444444444";
  const lastDay = "2030-01-01";
  const token = signRamp(id, lastDay);
  saveLicense(id, { secret_hash: macHash });
  useClockForTests(() => Math.floor(Date.UTC(2030, 5, 1) / 1000));
  const rollbackServer = listen(0);
  await new Promise((resolve) => rollbackServer.on("listening", resolve));
  const home = mkdtempSync(join(tmpdir(), "nightshift-rollback-"));
  const support = join(home, "Library", "Application Support", "warmth");
  mkdirSync(support, { recursive: true, mode: 0o700 });
  writeFileSync(join(support, "install-id"), `${id}\n`, { mode: 0o600 });
  writeFileSync(join(support, "license"), `${token}\n`, { mode: 0o600 });
  writeFileSync(join(support, "server"), `http://127.0.0.1:${rollbackServer.address().port}\n`);
  const run = (args, input = "") =>
    new Promise((resolve) => {
      const child = spawn(client, args, {
        cwd: repo,
        env: { ...process.env, HOME: home, CFFIXED_USER_HOME: home },
      });
      let out = "";
      child.stdout.on("data", (chunk) => {
        out += chunk;
      });
      child.stderr.on("data", (chunk) => {
        out += chunk;
      });
      child.stdin.end(input);
      child.on("close", (code) => resolve({ code, out: out.trim() }));
    });
  try {
    const before = await run(["license", token]);
    if (before.code !== 0 || before.out !== `Ramp is unlocked through ${lastDay}`) {
      throw new Error(`rollback: license before the refresh ${before.code} ${before.out}`);
    }
    const refresh = await run(["license", "secret", "--replace"], `${macSecret}\n`);
    if (refresh.code === 0) {
      throw new Error(`rollback: the 204 counted as a license ${refresh.out}`);
    }
    const after = await run(["license", token]);
    if (after.code === 0) {
      throw new Error(`rollback: license still unlocked after a later server time ${after.out}`);
    }
  } finally {
    useClockForTests(null);
    rollbackServer.close();
  }
}
await rollbackStaysExpired();

console.log(
  `unlocked through ${first.until}, checkout return through ${LIFETIME_UNTIL}, redirects refused, clock rollback stays expired`,
);
