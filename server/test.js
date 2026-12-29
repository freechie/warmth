// Server tests that run anywhere Node does (no macOS binary, no network, no
// real keys): node test.js. A throwaway Ed25519 key signs everything and
// Stripe is a local fake. Covers one-time payment checkout, webhook handling,
// refunds, held purchases, seats, install secrets, admin rebind/grant/reset,
// clock rollback tokens, alerts, and fixture hygiene.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash, generateKeyPairSync, verify } from "node:crypto";
import { createServer } from "node:http";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import Stripe from "stripe";
import {
  checkoutSessionObject,
  eventObject,
  fixture,
  fixtureApiVersion,
  fixtureNames,
  refundObject,
} from "./fixtures/stripe.js";

const work = mkdtempSync(join(tmpdir(), "nstest-"));
process.on("exit", () => {
  try {
    rmSync(work, { recursive: true, force: true });
  } catch {}
});
const { publicKey, privateKey } = generateKeyPairSync("ed25519");
const keyPath = join(work, "throwaway.pem");
writeFileSync(keyPath, privateKey.export({ type: "pkcs8", format: "pem" }), { mode: 0o600 });
process.env.WARMTH_LICENSE_KEY = keyPath;
process.env.WARMTH_LICENSE_STORE = join(work, "licenses.json");
process.env.STRIPE_WEBHOOK_SECRET = "whsec_nightshift_test";
process.env.STRIPE_PRICE_ID = "price_test";
delete process.env.STRIPE_SECRET_KEY;

const app = await import("./app.js");
const {
  LIFETIME_UNTIL,
  listen,
  signRamp,
  signTime,
  tokenPayload,
  saveLicense,
  licenseFor,
  stripeApiVersion,
  timeFloor,
  timeCeiling,
  useClockForTests,
} = app;

const A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const B = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const C = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const D = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";
const sha = (text) => createHash("sha256").update(text).digest("hex");
const secretFor = (installId) => sha(`secret:${installId}`);
let passed = 0;

function check(name, fn) {
  return Promise.resolve()
    .then(fn)
    .then(() => {
      passed++;
    })
    .catch((error) => {
      console.error(`fail ${name}`);
      throw error;
    });
}

function verifies(token, payload) {
  const dot = token.indexOf(".");
  const body = Buffer.from(token.slice(0, dot), "base64");
  const sig = Buffer.from(token.slice(dot + 1), "base64");
  return body.toString() === payload && verify(null, body, publicKey, sig);
}

const hooks = new Stripe("sk_test_local", { apiVersion: stripeApiVersion }).webhooks;
const created = [];
const billingChanges = [];
const billingDone = new Map();
const failingRefunds = new Set();
const refundedPayments = new Set();

function billingCall(kind, target, options) {
  const key = options?.idempotencyKey;
  billingChanges.push([kind, target, key]);
  if (key && billingDone.has(key)) {
    return { id: `${kind}_${target}` };
  }
  if (kind === "refund" && refundedPayments.has(target)) {
    throw Object.assign(new Error(`Charge ${target} has already been refunded.`), {
      type: "StripeInvalidRequestError",
      code: "charge_already_refunded",
    });
  }
  if (kind === "refund") {
    refundedPayments.add(target);
  }
  billingDone.set(key || `${kind}:${billingChanges.length}`, [kind, target]);
  return { id: `${kind}_${target}` };
}

const effects = (kind) => [...billingDone.values()].filter(([done]) => done === kind);
const stripeCalls = [];
const checkoutSessions = {};

const fake = {
  webhooks: hooks,
  refunds: {
    create: async (params, options) => {
      const target = params.payment_intent || params.charge;
      if (failingRefunds.has(target)) {
        throw Object.assign(new Error("refund declined secret-detail"), {
          type: "StripeInvalidRequestError",
        });
      }
      billingCall("refund", target, options);
      return refundObject(`re_${target}`, params);
    },
  },
  checkout: {
    sessions: {
      create: async (params) => {
        stripeCalls.push(["checkout", params]);
        created.push(params);
        return checkoutSessionObject(`cs_created_${created.length}`, {
          status: "open",
          payment_status: "unpaid",
          url: "https://checkout.stripe.com/c/pay/test",
        });
      },
      retrieve: async (id) => {
        if (checkoutSessions[id]) {
          return checkoutSessionObject(id, checkoutSessions[id]);
        }
        throw Object.assign(new Error(`No such checkout.session: '${id}' secret-detail`), {
          type: "StripeInvalidRequestError",
        });
      },
    },
  },
};

const testHooks = { afterRefund: null };
const server = listen(0, fake, { hooks: testHooks, rateLimit: false });
await new Promise((resolve) => server.on("listening", resolve));
const base = `http://127.0.0.1:${server.address().port}`;

let eventCount = 0;
async function webhookResponse(event) {
  const payload = JSON.stringify({ object: "event", ...event });
  const header = hooks.generateTestHeaderString({
    payload,
    secret: process.env.STRIPE_WEBHOOK_SECRET,
  });
  return fetch(`${base}/webhook`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "Stripe-Signature": header },
    body: payload,
  });
}

async function webhook(event, expected = 200) {
  const response = await webhookResponse(event);
  assert.equal(response.status, expected, await response.text());
}

function sessionPaidEvent(installId, sessionId, paymentIntent, buyerSecret = secretFor(installId), id = `evt_${++eventCount}`, customer = `cus_${installId.slice(0, 4)}`) {
  const session = {
    id: sessionId,
    mode: "payment",
    status: "complete",
    payment_status: "paid",
    client_reference_id: installId,
    subscription: null,
    payment_intent: paymentIntent,
    customer,
    metadata: {
      install_id: installId,
      secret_hash: sha(buyerSecret),
    },
  };
  checkoutSessions[sessionId] = session;
  return eventObject(id, "checkout.session.completed", checkoutSessionObject(sessionId, session));
}

function sessionPaid(sessionId, id = `evt_${++eventCount}`) {
  return eventObject(
    id,
    "checkout.session.completed",
    checkoutSessionObject(sessionId, checkoutSessions[sessionId]),
  );
}

function refundedEvent(paymentIntent, installId, { amount = 2000, refunded = 2000, id = `evt_${++eventCount}` } = {}) {
  return {
    id,
    object: "event",
    type: "charge.refunded",
    api_version: stripeApiVersion,
    data: {
      object: {
        id: `ch_${id}`,
        object: "charge",
        payment_intent: paymentIntent,
        amount,
        amount_refunded: refunded,
        refunded: refunded >= amount,
        metadata: installId ? { install_id: installId } : {},
      },
    },
  };
}

async function license(installId, headerSecret = secretFor(installId)) {
  const headers = { "Content-Type": "application/json" };
  if (headerSecret) {
    headers["X-Warmth-Secret"] = headerSecret;
  }
  const response = await fetch(`${base}/license`, {
    method: "POST",
    headers,
    body: JSON.stringify({ install_id: installId }),
  });
  return {
    status: response.status,
    body: response.status === 200 || response.status === 409 ? await response.json() : null,
    time: response.headers.get("x-warmth-time"),
  };
}

async function checkout(installId, headerSecret) {
  const headers = { "Content-Type": "application/json" };
  if (headerSecret) {
    headers["X-Warmth-Secret"] = headerSecret;
  }
  const response = await fetch(`${base}/checkout`, {
    method: "POST",
    headers,
    body: JSON.stringify({ install_id: installId }),
  });
  return { status: response.status, body: await response.json() };
}

async function buyPayment(installId, buyerSecret, sessionId, paymentIntent, customer = `cus_${installId.slice(0, 4)}`) {
  const started = await checkout(installId, buyerSecret);
  assert.equal(started.status, 200, JSON.stringify(started.body));
  assert.equal(created.at(-1).payment_intent_data.metadata.secret_hash, sha(buyerSecret));
  await webhook(sessionPaidEvent(installId, sessionId, paymentIntent, buyerSecret, `evt_${++eventCount}`, customer));
}

async function capturingErrors(fn) {
  const logged = [];
  const kept = console.error;
  console.error = (...parts) => logged.push(parts.join(" "));
  try {
    await fn();
  } finally {
    console.error = kept;
  }
  return logged;
}

const storeOf = () => JSON.parse(readFileSync(process.env.WARMTH_LICENSE_STORE, "utf8"));
function editStore(change) {
  const store = storeOf();
  change(store);
  writeFileSync(process.env.WARMTH_LICENSE_STORE, JSON.stringify(store));
}
const alertsPath = join(work, "alerts.jsonl");
const alerts = () =>
  existsSync(alertsPath)
    ? readFileSync(alertsPath, "utf8").trim().split("\n").filter(Boolean).map((line) => JSON.parse(line))
    : [];

// Finding 6: bound, unique, dated tokens.
await check("tokens are bound to the install", () => {
  const a = signRamp(A, "2027-10-01");
  const b = signRamp(B, "2027-10-01");
  assert.notEqual(a, b);
  assert.ok(verifies(a, `ramp:${A}:2027-10-01`));
  assert.ok(verifies(b, `ramp:${B}:2027-10-01`));
  assert.equal(tokenPayload(a), `ramp:${A}:2027-10-01`);
  assert.equal(signRamp(A.toUpperCase(), "2027-10-01"), a);
});
await check("no undated or unbound tokens", () => {
  assert.throws(() => signRamp(A));
  assert.throws(() => signRamp(A, ""));
  assert.throws(() => signRamp("ramp", "2027-10-01"));
  assert.throws(() => signRamp("", "2027-10-01"));
});

await check("one-time payment unlocks lifetime and ignores legacy invoice.paid", async () => {
  await webhook(sessionPaidEvent(A, "cs_a", "pi_a"));
  const got = await license(A);
  assert.equal(got.status, 200);
  assert.equal(got.body.until, LIFETIME_UNTIL);
  assert.ok(verifies(got.body.token, `ramp:${A}:${LIFETIME_UNTIL}`));
  await webhook(eventObject(`evt_${++eventCount}`, "invoice.paid", { id: "in_legacy" }));
  assert.equal((await license(A)).body.until, LIFETIME_UNTIL);
});

await check("the refresh carries a signed server time bound to the install", async () => {
  const before = Math.floor(Date.now() / 1000);
  const got = await license(A);
  const after = Math.floor(Date.now() / 1000);
  const [, id, seconds] = tokenPayload(got.time).split(":");
  assert.equal(id, A.toLowerCase());
  assert.ok(Number(seconds) >= before && Number(seconds) <= after);
  assert.ok(verifies(got.time, `warmth-time:${A.toLowerCase()}:${seconds}`));
  assert.ok(!verifies(got.time, `warmth-time:${B.toLowerCase()}:${seconds}`));
  assert.equal(got.body.time, undefined);
  assert.equal(tokenPayload(signTime(A.toUpperCase(), 5)), `warmth-time:${A.toLowerCase()}:5`);
  assert.throws(() => signTime("ramp", 5));
  assert.throws(() => signTime(A, -1));
  assert.throws(() => signTime(A, 1.5));
});

await check("a replayed payment event can't re-enable a refunded license", async () => {
  const first = sessionPaidEvent(B, "cs_b", "pi_b");
  await webhook(first);
  assert.equal((await license(B)).status, 200);
  await webhook(refundedEvent("pi_b", B));
  assert.equal((await license(B)).status, 410);
  await webhook(first);
  assert.equal((await license(B)).status, 410);
});

await check("a redelivered event id is handled once", async () => {
  const F = "ffffffff-ffff-4fff-8fff-ffffffffffff";
  const once = sessionPaidEvent(F, "cs_f", "pi_f", secretFor(F), "evt_once");
  await webhook(once);
  saveLicense(F, { until: "2027-01-01", active: false });
  await webhook(once);
  const row = storeOf().installs[F];
  assert.equal(row.until, "2027-01-01");
  assert.equal(row.active, false);
});

await check("event ids are recorded", () => {
  const store = storeOf();
  assert.ok(Object.keys(store.events).length >= eventCount - 1);
});

await check("an unbound legacy row is not served", async () => {
  const legacy = Buffer.from("ramp:2027-10-01").toString("base64") + ".AAAA";
  saveLicense(D, {
    token: legacy,
    until: "2027-10-01",
    active: true,
    customer: "cus_d",
    secret_hash: sha(secretFor(D)),
  });
  assert.equal((await license(D)).status, 204);
  assert.equal(licenseFor(D), null);
  assert.equal(storeOf().installs[D].token, legacy);
  assert.equal(app.rebindLicense(D, C), "no license");
  saveLicense(D, { token: signRamp(A, "2027-10-01") });
  assert.equal((await license(D)).status, 204);
  saveLicense(D, { token: signRamp(D, "2027-09-30") });
  assert.equal((await license(D)).status, 204);
  saveLicense(D, { token: signRamp(D, "2027-10-01") });
  assert.equal((await license(D)).status, 200);
});

await check("a revoked install gets 410", async () => {
  app.revokeLicense(D);
  assert.equal((await license(D)).status, 410);
});

await check("lapsed replies carry a signed server time", async () => {
  const at = timeFloor + 86400;
  useClockForTests(() => at);
  try {
    const revoked = await license(D);
    assert.equal(revoked.status, 410);
    assert.ok(verifies(revoked.time, `warmth-time:${D.toLowerCase()}:${at}`));
    const lapsed = await license(D, null);
    assert.equal(lapsed.status, 204);
    assert.ok(verifies(lapsed.time, `warmth-time:${D.toLowerCase()}:${at}`));
  } finally {
    useClockForTests(null);
  }
});

await check("no time is signed when the server clock is out of bounds", async () => {
  try {
    for (const at of [timeFloor - 1, timeCeiling + 1, 0, NaN]) {
      useClockForTests(() => at);
      const got = await license(D);
      assert.equal(got.status, 410);
      assert.equal(got.time, null);
    }
    for (const at of [timeFloor, timeCeiling]) {
      useClockForTests(() => at);
      assert.ok(verifies((await license(D)).time, `warmth-time:${D.toLowerCase()}:${at}`));
    }
  } finally {
    useClockForTests(null);
  }
});

const E = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee";
const secret = "f".repeat(64);
const hash = sha(secret);
await check("checkout records the secret's hash, never the secret", async () => {
  const got = await checkout(E, secret);
  assert.equal(got.status, 200);
  const params = created.at(-1);
  assert.equal(params.mode, "payment");
  assert.equal(params.customer_creation, "always");
  assert.equal(params.metadata.install_id, E);
  assert.equal(params.metadata.secret_hash, hash);
  assert.equal(params.payment_intent_data.metadata.install_id, E);
  assert.equal(params.payment_intent_data.metadata.secret_hash, hash);
  assert.ok(!JSON.stringify(params).includes(secret));
  await webhook(sessionPaidEvent(E, "cs_e", "pi_e", secret));
  const already = await checkout(E, secret);
  assert.equal(already.status, 409);
  assert.equal(already.body.error, "already licensed");
  assert.equal(already.body.url, null);
  const calls = stripeCalls.length;
  const other = await checkout(E, "0".repeat(64));
  assert.equal(other.status, 409);
  assert.deepEqual(other.body, { error: "contact support" });
  assert.equal(stripeCalls.length, calls);
  const none = await checkout(E, null);
  assert.equal(none.status, 400);
  assert.deepEqual(none.body, { error: "install secret" });
  const stored = storeOf();
  assert.equal(stored.installs[E].secret_hash, hash);
  assert.ok(!JSON.stringify(stored).includes(secret));
});

await check("the license is served only with the install's secret", async () => {
  assert.equal((await license(E, null)).status, 204);
  assert.equal((await license(E)).status, 204);
  assert.equal((await license(E, "0".repeat(64))).status, 204);
  assert.equal((await license(E, "not hex")).status, 204);
  const got = await license(E, secret);
  assert.equal(got.status, 200);
  assert.ok(verifies(got.body.token, `ramp:${E}:${LIFETIME_UNTIL}`));
  const get = await fetch(`${base}/license?install_id=${E}`, {
    headers: { "X-Warmth-Secret": secret },
  });
  assert.equal(get.status, 404);
  const N = "99999999-9999-4999-8999-99999999999b";
  saveLicense(N, { active: true, until: "2028-01-01", token: signRamp(N, "2028-01-01") });
  assert.equal(licenseFor(N).until, "2028-01-01");
  assert.equal((await license(N, null)).status, 204);
  assert.equal((await license(N)).status, 204);
});

const E2 = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee2";
await check("there is no HTTP rebind", async () => {
  const response = await fetch(`${base}/rebind`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Warmth-Secret": secret },
    body: JSON.stringify({ from: E, install_id: E2 }),
  });
  assert.equal(response.status, 404);
});

await check("admin rebind moves the license and later refund follows it", async () => {
  const moved = app.rebindLicense(E, E2);
  assert.equal(moved.until, LIFETIME_UNTIL);
  assert.ok(verifies(moved.token, `ramp:${E2}:${LIFETIME_UNTIL}`));
  assert.equal(storeOf().installs[E], undefined);
  assert.equal((await license(E, secret)).status, 204);
  assert.equal((await license(E2, secret)).status, 200);
  assert.equal(app.rebindLicense(E, E2), "no license");
  // Refund names the old install id; payment_intent index routes to E2.
  await webhook(refundedEvent("pi_e", E));
  assert.equal((await license(E2, secret)).status, 410);
});

const attackerSecret = "1".repeat(64);
const victimSecret = "2".repeat(64);

await check("a license moved onto a victim's id and away captures nothing", async () => {
  const A1 = "a1111111-1111-4111-8111-111111111111";
  const A2 = "a2222222-2222-4222-8222-222222222222";
  const V = "c3333333-3333-4333-8333-333333333333";
  await buyPayment(A1, attackerSecret, "cs_atk1", "pi_atk1", "cus_atk1");
  assert.equal(typeof app.rebindLicense(A1, V), "object");
  assert.equal(typeof app.rebindLicense(V, A2), "object");
  assert.equal((await license(A2, attackerSecret)).body.until, LIFETIME_UNTIL);
  await buyPayment(V, victimSecret, "cs_vic1", "pi_vic1", "cus_vic1");
  const mine = await license(V, victimSecret);
  assert.equal(mine.status, 200);
  assert.ok(verifies(mine.body.token, `ramp:${V}:${LIFETIME_UNTIL}`));
  const stored = storeOf();
  assert.ok(!JSON.stringify(stored.installs[A2]).includes("pi_vic1"));
  assert.notEqual(stored.installs[A2].customer, stored.installs[V].customer);
  assert.equal((await license(V, attackerSecret)).status, 204);
});

await check("a license moved onto a victim's id captures none of the victim's purchase", async () => {
  const B1 = "b4444444-4444-4444-8444-444444444444";
  const W = "c5555555-5555-4555-8555-555555555555";
  await buyPayment(B1, attackerSecret, "cs_atk2", "pi_atk2", "cus_atk2");
  assert.equal(typeof app.rebindLicense(B1, W), "object");
  assert.equal((await license(W, victimSecret)).status, 204);
  const calls = stripeCalls.length;
  const refused = await checkout(W, victimSecret);
  assert.equal(refused.status, 409);
  assert.equal(refused.body.url, undefined);
  assert.equal(stripeCalls.length, calls);
  const logged = await capturingErrors(() =>
    webhook(sessionPaidEvent(W, "cs_vic2", "pi_vic2", victimSecret)),
  );
  assert.equal(logged.filter((line) => line.startsWith("MISMATCHED-PURCHASE")).length, 1);
  assert.ok(effects("refund").some(([, target]) => target === "pi_vic2"));
  assert.equal((await license(W, attackerSecret)).body.until, LIFETIME_UNTIL);
  assert.ok(!JSON.stringify(storeOf().installs[W]).includes("pi_vic2"));
  assert.deepEqual((await license(W, victimSecret)).body, {
    error: "refunded",
    message: "This purchase was refunded; contact support",
  });
});

await check("admin grants and rebinds", async () => {
  const K = "99999999-9999-4999-8999-999999999995";
  const K2 = "99999999-9999-4999-8999-999999999996";
  assert.equal(app.grantLicense(K, "not a day"), null);
  assert.equal(app.grantLicense(K, "2027-02-30"), null);
  const granted = app.grantLicense(K.toUpperCase(), LIFETIME_UNTIL);
  assert.equal(granted.until, LIFETIME_UNTIL);
  assert.match(granted.secret, /^[0-9a-f]{64}$/);
  let stored = storeOf();
  assert.equal(stored.installs[K].secret_hash, sha(granted.secret));
  assert.ok(!JSON.stringify(stored).includes(granted.secret));
  assert.equal((await license(K)).status, 204);
  const got = await license(K, granted.secret);
  assert.ok(verifies(got.body.token, `ramp:${K}:${LIFETIME_UNTIL}`));
  const regranted = app.grantLicense(K, LIFETIME_UNTIL);
  assert.match(regranted.secret, /^[0-9a-f]{64}$/);
  assert.notEqual(regranted.secret, granted.secret);
  assert.equal(regranted.previous_secret.source, "grant");
  assert.equal((await license(K, granted.secret)).status, 204);
  assert.equal((await license(K, regranted.secret)).status, 200);
  const kept = app.grantLicense(K, LIFETIME_UNTIL, { keepSecret: true });
  assert.equal(kept.secret, undefined);
  assert.equal(kept.previous_secret.source, "grant");
  assert.equal((await license(K, regranted.secret)).status, 200);
  assert.equal(app.rebindLicense(K, K2).until, LIFETIME_UNTIL);
  assert.equal((await license(K, regranted.secret)).status, 204);
  assert.ok(verifies((await license(K2, regranted.secret)).body.token, `ramp:${K2}:${LIFETIME_UNTIL}`));
  assert.equal(storeOf().installs[K], undefined);
});

await check("admin rebind refuses a destination with a license or a secret", async () => {
  const L = "99999999-9999-4999-8999-999999999997";
  const L2 = "99999999-9999-4999-8999-999999999998";
  const L3 = "99999999-9999-4999-8999-999999999999";
  const grantL = app.grantLicense(L, "2027-08-01");
  const grantL2 = app.grantLicense(L2, "2027-09-01");
  assert.equal(app.rebindLicense(L, L2), "destination has a license or a secret");
  assert.equal((await license(L2, grantL2.secret)).body.until, "2027-09-01");
  saveLicense(L3, { secret_hash: sha("3".repeat(64)) });
  assert.equal(app.rebindLicense(L, L3), "destination has a license or a secret");
  assert.equal(app.rebindLicense(L, L3, { force: true }).until, "2027-08-01");
  const stored = storeOf();
  assert.equal(stored.installs[L], undefined);
  assert.equal(stored.installs[L3].secret_hash, sha(grantL.secret));
  assert.equal(stored.archived.at(-1).install, L3);
  assert.ok(verifies((await license(L3, grantL.secret)).body.token, `ramp:${L3}:2027-08-01`));
});

await check("admin reset-secret makes a new secret, shown once", async () => {
  const R = "99999999-9999-4999-8999-99999999999a";
  const oldSecret = "4".repeat(64);
  await buyPayment(R, oldSecret, "cs_r", "pi_r");
  const reset = app.resetSecret(R);
  assert.match(reset.secret, /^[0-9a-f]{64}$/);
  assert.equal(app.resetSecret("not an id"), null);
  assert.equal(app.resetSecret("99999999-9999-4999-8999-9999999999ff"), null);
  const stored = storeOf();
  assert.equal(stored.installs[R].secret_hash, sha(reset.secret));
  assert.ok(!JSON.stringify(stored).includes(reset.secret));
  assert.equal((await license(R, oldSecret)).status, 204);
  const got = await license(R, reset.secret);
  assert.equal(got.status, 200);
  assert.equal(got.body.until, LIFETIME_UNTIL);
  assert.equal((await checkout(R, reset.secret)).status, 409);
});

await check("a grant returns already licensed with null url", async () => {
  const G2 = "99999999-9999-4999-8999-99999999999c";
  const granted = app.grantLicense(G2, "2027-12-01");
  const got = await checkout(G2, granted.secret);
  assert.equal(got.status, 409);
  assert.equal(got.body.error, "already licensed");
  assert.equal(got.body.url, null);
});

await check("a purchase replaces an unused row with no secret, with no alert", async () => {
  const Y = "99999999-9999-4999-8999-99999999999e";
  saveLicense(Y, {
    periods: { pi_y_old: "2026-07-01" },
    canceled: ["pi_y_old"],
    until: "2026-07-01",
    active: false,
  });
  const before = alerts().length;
  await buyPayment(Y, "7".repeat(64), "cs_y_new", "pi_y_new");
  assert.equal(alerts().length, before);
  assert.equal((await license(Y, "7".repeat(64))).body.until, LIFETIME_UNTIL);
});

const lapsedVictim = "e1111111-1111-4111-8111-111111111111";
const lapsedSecret = "c".repeat(64);
const lapsedStranger = "d".repeat(64);
let lapsedBefore;
await check("a stranger's checkout on a lapsed customer's id is refused", async () => {
  const V = lapsedVictim;
  const opened = await checkout(V, lapsedStranger);
  assert.equal(opened.status, 200);
  const metadata = created.at(-1).payment_intent_data.metadata;
  checkoutSessions.cs_m1 = {
    mode: "payment",
    status: "complete",
    payment_status: "paid",
    client_reference_id: V,
    subscription: null,
    payment_intent: "pi_m1",
    customer: "cus_m1",
    metadata,
  };
  saveLicense(V, {
    secret_hash: sha(lapsedSecret),
    until: "2026-04-01",
    active: false,
    token: signRamp(V, "2026-04-01"),
  });
  assert.equal((await license(V, lapsedSecret)).status, 204);
  lapsedBefore = JSON.stringify(storeOf().installs[V]);
  const calls = stripeCalls.length;
  const refused = await checkout(V, lapsedStranger);
  assert.equal(refused.status, 409);
  assert.deepEqual(refused.body, { error: "contact support" });
  assert.equal(stripeCalls.length, calls);
  assert.equal(JSON.stringify(storeOf().installs[V]), lapsedBefore);
});

await check("a stranger's late payment on a lapsed id is held and refunded", async () => {
  const V = lapsedVictim;
  const archivedBefore = (storeOf().archived || []).length;
  const changes = billingChanges.length;
  await capturingErrors(() => webhook(sessionPaid("cs_m1")));
  assert.equal(JSON.stringify(storeOf().installs[V]), lapsedBefore);
  assert.equal((storeOf().archived || []).length, archivedBefore);
  assert.deepEqual(billingChanges.slice(changes), [["refund", "pi_m1", "refund-cs_m1"]]);
  assert.equal(storeOf().held.find((entry) => entry.subscription === "pi_m1").status, "refunded");
  assert.equal((await license(V, lapsedStranger)).body?.error, "refunded");
});

await check("the lapsed customer still buys again with their own secret", async () => {
  const V = lapsedVictim;
  await buyPayment(V, lapsedSecret, "cs_back", "pi_back");
  const back = await license(V, lapsedSecret);
  assert.equal(back.status, 200);
  assert.equal(back.body.until, LIFETIME_UNTIL);
  assert.ok(verifies(back.body.token, `ramp:${V}:${LIFETIME_UNTIL}`));
  assert.equal(storeOf().installs[V].secret_hash, sha(lapsedSecret));
});

const lockoutVictim = "d6666666-6666-4666-8666-666666666666";
const lockoutVictimSecret = "8".repeat(64);
const lockoutAttackerSecret = "9".repeat(64);
await check("the lockout purchase is refused at checkout, before any Stripe call", async () => {
  await buyPayment(lockoutVictim, lockoutVictimSecret, "cs_lv", "pi_lv");
  const before = readFileSync(process.env.WARMTH_LICENSE_STORE, "utf8");
  const calls = stripeCalls.length;
  const sessions = created.length;
  const got = await checkout(lockoutVictim, lockoutAttackerSecret);
  assert.equal(got.status, 409);
  assert.deepEqual(got.body, { error: "contact support" });
  assert.equal(stripeCalls.length, calls);
  assert.equal(created.length, sessions);
  assert.equal(readFileSync(process.env.WARMTH_LICENSE_STORE, "utf8"), before);
  const mine = await license(lockoutVictim, lockoutVictimSecret);
  assert.equal(mine.status, 200);
  assert.equal(mine.body.until, LIFETIME_UNTIL);
});

async function openThenPay({ victim, victimSecret: theirs, attacker, paymentIntent, session, victimSession, victimPi }) {
  const opened = await checkout(victim, attacker);
  assert.equal(opened.status, 200);
  const metadata = created.at(-1).payment_intent_data.metadata;
  await buyPayment(victim, theirs, victimSession, victimPi);
  checkoutSessions[session] = {
    mode: "payment",
    status: "complete",
    payment_status: "paid",
    client_reference_id: victim,
    subscription: null,
    payment_intent: paymentIntent,
    customer: `cus_${paymentIntent}`,
    metadata,
  };
}

await check("a lockout checkout paid later changes nothing for the victim", async () => {
  const V = "d7777777-7777-4777-8777-777777777777";
  const vSecret = "a".repeat(64);
  await openThenPay({
    victim: V,
    victimSecret: vSecret,
    attacker: lockoutAttackerSecret,
    paymentIntent: "pi_lock1",
    session: "cs_lock1",
    victimSession: "cs_v1",
    victimPi: "pi_v1",
  });
  const victimBefore = JSON.stringify(storeOf().installs[V]);
  const archivedBefore = (storeOf().archived || []).length;
  const changes = billingChanges.length;
  let returned;
  await capturingErrors(async () => {
    await webhook(sessionPaid("cs_lock1"));
    returned = await fetch(`${base}/success?session_id=cs_lock1`, { redirect: "manual" });
  });
  assert.equal(JSON.stringify(storeOf().installs[V]), victimBefore);
  assert.equal((storeOf().archived || []).length, archivedBefore);
  assert.equal((await license(V, vSecret)).body.until, LIFETIME_UNTIL);
  assert.equal(returned.status, 409);
  assert.equal(await returned.text(), "This purchase was refunded; contact support");
  assert.equal(returned.headers.get("location"), null);
  const told = await license(V, lockoutAttackerSecret);
  assert.equal(told.status, 409);
  assert.deepEqual(told.body, {
    error: "refunded",
    message: "This purchase was refunded; contact support",
  });
  assert.equal((await license(V, "0".repeat(64))).status, 204);
  assert.equal((await license(V, null)).status, 204);
  assert.deepEqual(billingChanges.slice(changes), [["refund", "pi_lock1", "refund-cs_lock1"]]);
  const held = storeOf().held.find((entry) => entry.subscription === "pi_lock1");
  assert.equal(held.install, V);
  assert.equal(held.status, "refunded");
  assert.equal(storeOf().subscriptions.pi_lock1, null);
  assert.equal(
    alerts().filter((entry) => entry.kind === "MISMATCHED-PURCHASE" && entry.session === "cs_lock1").length,
    1,
  );
});

await check("replays for a held session refund once", async () => {
  const V = "d8888888-8888-4888-8888-888888888888";
  await openThenPay({
    victim: V,
    victimSecret: "b".repeat(64),
    attacker: lockoutAttackerSecret,
    paymentIntent: "pi_lock2",
    session: "cs_lock2",
    victimSession: "cs_v2",
    victimPi: "pi_v2",
  });
  const changes = billingChanges.length;
  const first = sessionPaid("cs_lock2");
  await capturingErrors(async () => {
    await webhook(first);
    await webhook(first);
  });
  const calls = billingChanges.slice(changes);
  assert.deepEqual(calls.filter(([kind]) => kind === "refund"), [["refund", "pi_lock2", "refund-cs_lock2"]]);
  assert.equal(alerts().filter((entry) => entry.session === "cs_lock2").length, 1);
  assert.equal((await license(V, "b".repeat(64))).body.until, LIFETIME_UNTIL);
});

await check("a crash between the refund and its record doesn't refund twice", async () => {
  const V = "d9999999-9999-4999-8999-999999999999";
  await openThenPay({
    victim: V,
    victimSecret: "c".repeat(64),
    attacker: lockoutAttackerSecret,
    paymentIntent: "pi_lock3",
    session: "cs_lock3",
    victimSession: "cs_v3",
    victimPi: "pi_v3",
  });
  const changes = billingChanges.length;
  const event = sessionPaid("cs_lock3");
  testHooks.afterRefund = () => {
    testHooks.afterRefund = null;
    throw new Error("crash after the refund");
  };
  await capturingErrors(() => webhook(event, 500));
  assert.equal(storeOf().held.find((entry) => entry.subscription === "pi_lock3").status, "pending");
  await capturingErrors(() => webhook(event));
  const calls = billingChanges.slice(changes);
  assert.equal(calls.filter(([kind]) => kind === "refund").length, 2);
  assert.ok(calls.every(([kind, , key]) => key === `${kind}-cs_lock3`));
  assert.equal(effects("refund").filter(([, target]) => target === "pi_lock3").length, 1);
  assert.equal(storeOf().held.find((entry) => entry.subscription === "pi_lock3").status, "refunded");
  assert.equal(alerts().filter((entry) => entry.session === "cs_lock3").length, 1);
});

await check("a failed refund stays held, alerts once, and is retried", async () => {
  const V = "daaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  await openThenPay({
    victim: V,
    victimSecret: "d".repeat(64),
    attacker: lockoutAttackerSecret,
    paymentIntent: "pi_lock4",
    session: "cs_lock4",
    victimSession: "cs_v4",
    victimPi: "pi_v4",
  });
  failingRefunds.add("pi_lock4");
  const event = sessionPaid("cs_lock4");
  await capturingErrors(async () => {
    await webhook(event, 502);
    await webhook(event, 502);
  });
  assert.equal(storeOf().held.find((entry) => entry.subscription === "pi_lock4").status, "failed");
  assert.equal(
    alerts().filter((entry) => entry.kind === "REFUND-FAILED" && entry.session === "cs_lock4").length,
    1,
  );
  failingRefunds.delete("pi_lock4");
  await capturingErrors(() => webhook(event));
  assert.equal(storeOf().held.find((entry) => entry.subscription === "pi_lock4").status, "refunded");
  assert.equal(effects("refund").filter(([, target]) => target === "pi_lock4").length, 1);
  assert.equal((await license(V, "d".repeat(64))).body.until, LIFETIME_UNTIL);
});

await check("a retry past the idempotency window finishes without a second refund", async () => {
  const V = "deeeeeee-eeee-4eee-8eee-eeeeeeeeeeee";
  await openThenPay({
    victim: V,
    victimSecret: "5".repeat(64),
    attacker: lockoutAttackerSecret,
    paymentIntent: "pi_lock6",
    session: "cs_lock6",
    victimSession: "cs_v6",
    victimPi: "pi_v6",
  });
  const event = sessionPaid("cs_lock6");
  testHooks.afterRefund = () => {
    testHooks.afterRefund = null;
    throw new Error("crash after the refund");
  };
  await capturingErrors(() => webhook(event, 500));
  billingDone.delete("refund-cs_lock6");
  await capturingErrors(() => webhook(event));
  const held = storeOf().held.find((entry) => entry.subscription === "pi_lock6");
  assert.equal(held.status, "refunded");
  assert.equal(alerts().filter((entry) => entry.kind === "REFUND-FAILED" && entry.session === "cs_lock6").length, 0);
  assert.ok(refundedPayments.has("pi_lock6"));
  assert.equal(
    billingChanges.filter(([kind, target]) => kind === "refund" && target === "pi_lock6").length,
    2,
  );
});

const heldSuccess = (session) =>
  fetch(`${base}/success?session_id=${session}`, { redirect: "manual" });

await check("the held buyer is told pending until the refund succeeds, then refunded", async () => {
  const V = "e7777777-7777-4777-8777-777777777774";
  await openThenPay({
    victim: V,
    victimSecret: "2".repeat(64),
    attacker: lockoutAttackerSecret,
    paymentIntent: "pi_lock10",
    session: "cs_lock10",
    victimSession: "cs_v10",
    victimPi: "pi_v10",
  });
  failingRefunds.add("pi_lock10");
  let early;
  await capturingErrors(async () => {
    await webhook(sessionPaid("cs_lock10"), 502);
    early = await heldSuccess("cs_lock10");
  });
  const pending = { error: "pending", message: "This purchase is being reversed; contact support" };
  assert.equal(early.status, 409);
  assert.equal(await early.text(), pending.message);
  assert.deepEqual((await license(V, lockoutAttackerSecret)).body, pending);
  assert.equal((await license(V, null)).status, 204);
  failingRefunds.delete("pi_lock10");
  let late;
  await capturingErrors(async () => {
    late = await heldSuccess("cs_lock10");
  });
  assert.equal(late.status, 409);
  assert.equal(await late.text(), "This purchase was refunded; contact support");
  assert.deepEqual((await license(V, lockoutAttackerSecret)).body, {
    error: "refunded",
    message: "This purchase was refunded; contact support",
  });
  assert.equal(effects("refund").filter(([, target]) => target === "pi_lock10").length, 1);
  assert.equal((await license(V, "2".repeat(64))).body.until, LIFETIME_UNTIL);
});

await check("events in another API version are handled and logged once", async () => {
  const other = { ...refundedEvent("pi_nobody", null), api_version: "2024-06-20" };
  const logged = await capturingErrors(async () => {
    await webhook(other);
    await webhook({ ...other, id: `evt_${++eventCount}` });
  });
  assert.equal(
    logged.filter((line) => line.startsWith("WEBHOOK-VERSION: event api_version 2024-06-20")).length,
    1,
  );
});

const personalKey = (key) =>
  key === "name" ||
  key.endsWith("_name") ||
  key === "phone" ||
  key.endsWith("_phone") ||
  ["line1", "line2", "postal_code", "city", "state", "fingerprint"].includes(key);
function personalLeaks(value, path = "") {
  if (Array.isArray(value)) {
    return value.flatMap((entry, index) => personalLeaks(entry, `${path}[${index}]`));
  }
  if (!value || typeof value !== "object") {
    return [];
  }
  return Object.entries(value).flatMap(([key, entry]) => {
    const at = path ? `${path}.${key}` : key;
    if (personalKey(key)) {
      return entry === null ? [] : [at];
    }
    if (key === "last4") {
      return entry === null || entry === "4242" ? [] : [at];
    }
    return personalLeaks(entry, at);
  });
}

await check("the Stripe fixtures are the pinned version and carry nothing secret", () => {
  assert.equal(fixtureApiVersion, stripeApiVersion);
  const names = fixtureNames();
  for (const needed of ["refund"]) {
    assert.ok(names.includes(needed), needed);
  }
  for (const name of names) {
    const text = readFileSync(
      join(dirname(fileURLToPath(import.meta.url)), "fixtures", "stripe-2026-03-25", `${name}.json`),
      "utf8",
    );
    const parsed = JSON.parse(text);
    if (parsed.object === "event") {
      assert.equal(parsed.api_version, stripeApiVersion, name);
      assert.equal(parsed.livemode, false, name);
    }
    assert.ok(!/(sk|rk|pk)_(test|live)_|whsec_|_secret_/.test(text), name);
    assert.ok(!/"client_secret":\s*"/.test(text), name);
    assert.ok(!/https?:\/\/(?!example\.invalid\/)/.test(text), name);
    assert.ok(!/@(?!example\.invalid")/.test(text), name);
    assert.ok(!/"livemode":\s*true/.test(text), name);
    assert.deepEqual(personalLeaks(parsed), [], name);
    assert.ok(!/"(?!0+")[0-9]{10,}"/.test(text), name);
    for (const id of text.match(/"[a-z]+_(?:test_)?[A-Za-z0-9]{10,}"/g) || []) {
      assert.match(id, /fixture\d{4}"$|_[a-z_]+"$/, `${name} ${id}`);
    }
  }
});

await check("an expired customer buys again", async () => {
  const X = "dfffffff-ffff-4fff-8fff-ffffffffffff";
  const mine = "3".repeat(64);
  saveLicense(X, {
    secret_hash: sha(mine),
    until: "2026-03-01",
    active: true,
    token: signRamp(X, "2026-03-01"),
  });
  assert.equal((await license(X, mine)).status, 204);
  await buyPayment(X, mine, "cs_again", "pi_again");
  const got = await license(X, mine);
  assert.equal(got.status, 200);
  assert.equal(got.body.until, LIFETIME_UNTIL);
  assert.ok(verifies(got.body.token, `ramp:${X}:${LIFETIME_UNTIL}`));
  assert.equal(storeOf().installs[X].secret_hash, sha(mine));
});

await check("a customer buys again after reset-secret", async () => {
  const X = "e0000000-0000-4000-8000-000000000001";
  saveLicense(X, {
    secret_hash: sha("4".repeat(64)),
    until: "2026-02-01",
    active: false,
    token: signRamp(X, "2026-02-01"),
  });
  const reset = app.resetSecret(X);
  assert.deepEqual((await checkout(X, "4".repeat(64))).body, { error: "contact support" });
  await buyPayment(X, reset.secret, "cs_found", "pi_found");
  const got = await license(X, reset.secret);
  assert.equal(got.status, 200);
  assert.equal(got.body.until, LIFETIME_UNTIL);
  assert.equal(storeOf().installs[X].secret_hash, sha(reset.secret));
});

await check("/success serves the token once, and only within an hour", async () => {
  const S = "dbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
  const S2 = "dccccccc-cccc-4ccc-8ccc-cccccccccccc";
  await buyPayment(S, secretFor(S), "cs_s", "pi_s");
  await buyPayment(S2, secretFor(S2), "cs_s2", "pi_s2");
  const success = (session) => fetch(`${base}/success?session_id=${session}`, { redirect: "manual" });
  const once = await success("cs_s");
  assert.equal(once.status, 302);
  assert.ok(once.headers.get("location").startsWith("warmth://license?token="));
  assert.equal((await success("cs_s")).status, 202);
  editStore((store) => {
    store.sessions.cs_s2.completed_at -= 3601;
  });
  assert.equal((await success("cs_s2")).status, 202);
  assert.equal((await license(S2)).body.until, LIFETIME_UNTIL);
});

await check("alerts go to alerts.jsonl and the support webhook, without secrets", async () => {
  const received = [];
  const hook = createServer((req, res) => {
    let body = "";
    req.on("data", (chunk) => {
      body += chunk;
    });
    req.on("end", () => {
      received.push(JSON.parse(body));
      res.end();
    });
  });
  await new Promise((resolve) => hook.listen(0, "127.0.0.1", resolve));
  process.env.SUPPORT_ALERT_WEBHOOK_URL = `http://127.0.0.1:${hook.address().port}/alerts`;
  const V = "dddddddd-1111-4111-8111-dddddddddddd";
  await openThenPay({
    victim: V,
    victimSecret: "e".repeat(64),
    attacker: lockoutAttackerSecret,
    paymentIntent: "pi_lock5",
    session: "cs_lock5",
    victimSession: "cs_v5",
    victimPi: "pi_v5",
  });
  try {
    await capturingErrors(() => webhook(sessionPaid("cs_lock5")));
    await app.flushAlerts();
  } finally {
    delete process.env.SUPPORT_ALERT_WEBHOOK_URL;
    hook.close();
  }
  assert.equal(received.length, 1);
  assert.equal(received[0].kind, "MISMATCHED-PURCHASE");
  assert.equal(received[0].session, "cs_lock5");
  assert.ok(received[0].message.startsWith("MISMATCHED-PURCHASE: install "));
  const text = readFileSync(alertsPath, "utf8");
  const stored = storeOf();
  const hashes = [
    ...Object.values(stored.installs).map((row) => row.secret_hash),
    ...[lockoutAttackerSecret, lockoutVictimSecret, attackerSecret, victimSecret].flatMap((s) => [s, sha(s)]),
  ].filter(Boolean);
  for (const value of hashes) {
    assert.ok(!text.includes(value));
  }
  const listed = spawnSync(process.execPath, ["admin.js", "alerts"], {
    cwd: dirname(fileURLToPath(import.meta.url)),
    env: process.env,
    encoding: "utf8",
  });
  assert.equal(listed.status, 0, listed.stderr);
  assert.ok(listed.stdout.includes("MISMATCHED-PURCHASE: install dddddddd-1111"), listed.stdout);
  assert.ok(listed.stdout.includes(`alerts in ${alertsPath}`));
});

await check("Stripe errors don't leak", async () => {
  const response = await fetch(`${base}/success?session_id=cs_x`);
  assert.equal(response.status, 502);
  const text = await response.text();
  assert.ok(!text.includes("secret-detail"), text);
  assert.ok(!text.includes("No such"), text);
});
await check("bad JSON is a plain 400", async () => {
  const response = await fetch(`${base}/checkout`, { method: "POST", body: "{" });
  assert.equal(response.status, 400);
  assert.deepEqual(await response.json(), { error: "bad request" });
});
await check("a bad webhook signature is a plain 400", async () => {
  const response = await fetch(`${base}/webhook`, {
    method: "POST",
    headers: { "Stripe-Signature": "t=1,v1=00" },
    body: "{}",
  });
  assert.equal(response.status, 400);
  assert.deepEqual(await response.json(), { error: "bad request" });
});
await check("an unreadable store is a plain 503 and is left alone", async () => {
  const kept = process.env.WARMTH_LICENSE_STORE;
  const corrupt = join(work, "corrupt.json");
  writeFileSync(corrupt, "{");
  process.env.WARMTH_LICENSE_STORE = corrupt;
  const got = await fetch(`${base}/license`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Warmth-Secret": secretFor(A) },
    body: JSON.stringify({ install_id: A }),
  });
  assert.equal(got.status, 503);
  assert.deepEqual(await got.json(), { error: "service unavailable" });
  assert.equal(readFileSync(corrupt, "utf8"), "{");
  process.env.WARMTH_LICENSE_STORE = kept;
});

await check(".env.example carries no secrets", () => {
  const here = dirname(fileURLToPath(import.meta.url));
  const patterns = readFileSync(join(here, "..", "scripts", "secret-patterns.txt"), "utf8")
    .split("\n")
    .filter((line) => line.trim() !== "" && !line.startsWith("#"))
    .map((line) => new RegExp(line));
  assert.ok(patterns.length > 0);
  const found = [];
  readFileSync(join(here, ".env.example"), "utf8")
    .split(/\r?\n/)
    .forEach((line, index) => {
      const text = line.trim();
      if (text === "" || text.startsWith("#")) return;
      const match = text.match(/^([A-Z0-9_]+)=(.*)$/);
      const name = match ? match[1] : `line ${index + 1}`;
      const value = match ? match[2].trim() : text;
      if (match && /SECRET|KEY|TOKEN/.test(name) && value !== "") {
        found.push(`${name} must be empty`);
      } else if (/^["']?(sk_|rk_|whsec_)/.test(value)) {
        found.push(`${name} holds a Stripe secret prefix`);
      } else if (patterns.some((pattern) => pattern.test(text))) {
        found.push(`${name} looks like a Stripe secret`);
      } else if (!match) {
        found.push(`${name} isn't KEY=value`);
      }
    });
  assert.ok(found.length === 0, `.env.example: ${found.join("; ")}`);
});

const S1 = "51111111-1111-4111-8111-111111111111";
const S2 = "52222222-2222-4222-8222-222222222222";
const S3 = "53333333-3333-4333-8333-333333333333";
const CX = "55555555-5555-4555-8555-555555555555";
const GX = "56666666-6666-4666-8666-666666666666";
async function seats(path, installId, headerSecret, extra = {}) {
  const headers = { "Content-Type": "application/json" };
  if (headerSecret) {
    headers["X-Warmth-Secret"] = headerSecret;
  }
  const response = await fetch(`${base}${path}`, {
    method: "POST",
    headers,
    body: JSON.stringify({ install_id: installId, ...extra }),
  });
  const text = await response.text();
  return { status: response.status, body: text ? JSON.parse(text) : null };
}

await check("a second Mac rides the paying Mac's purchase", async () => {
  await buyPayment(S1, secretFor(S1), "cs_s1", "pi_s1", "cus_5111");
  assert.equal((await license(S1)).status, 200);

  const granted = app.grantLicense(GX, "2028-01-01");
  const grantMint = await seats("/seats/code", GX, granted.secret);
  assert.equal(grantMint.status, 409);
  assert.equal(grantMint.body.error, "grant");

  assert.equal((await seats("/seats/code", S1, null)).status, 204);
  assert.equal((await seats("/seats/code", S1, "0".repeat(64))).status, 204);

  const minted = await seats("/seats/code", S1, secretFor(S1));
  assert.equal(minted.status, 200);
  assert.match(minted.body.code, /^[0-9a-f]{10}$/);
  assert.equal(minted.body.cap, 2);
  const code = minted.body.code;
  const stored = storeOf();
  assert.equal(stored.subscriptions.pi_s1, S1);
  assert.ok(!JSON.stringify(stored.seat_codes).includes(code));

  saveLicense(CX, { secret_hash: sha("ab".repeat(32)), secret_source: "purchase" });
  const claimed = await seats("/seats", CX, secretFor(CX), { code });
  assert.equal(claimed.status, 409);
  assert.equal(claimed.body.error, "claimed");

  assert.equal((await seats("/seats", S2, secretFor(S2), { code: "nope" })).status, 404);
  const joined = await seats("/seats", S2, secretFor(S2), { code });
  assert.equal(joined.status, 200);
  assert.equal(joined.body.until, LIFETIME_UNTIL);
  assert.ok(verifies(joined.body.token, `ramp:${S2}:${LIFETIME_UNTIL}`));
  assert.equal((await seats("/seats", S3, secretFor(S3), { code })).status, 404);
  assert.equal((await license(S2)).status, 200);
  assert.equal((await license(S2, secretFor(S1))).status, 204);

  const full = await seats("/seats/code", S2, secretFor(S2));
  assert.equal(full.status, 409);
  assert.equal(full.body.error, "full");
  assert.equal(full.body.cap, 2);

  const after = storeOf();
  assert.equal(after.subscriptions.pi_s1, S1);
  assert.equal(after.installs[S2].seat, "cus_5111");
  assert.equal(after.installs[S2].subscription, undefined);

  await webhook(refundedEvent("pi_s1", S1));
  assert.equal((await license(S1)).status, 410);
  assert.equal((await license(S2)).status, 410);
});

await check("uppercase install_id normalizes to lowercase across paid, license, checkout, and revoke", async () => {
  const U = "57777777-aaaa-4bbb-8ccc-dddddddddddd";
  const U_UP = U.toUpperCase();
  await webhook(sessionPaidEvent(U_UP, "cs_u1", "pi_u1", secretFor(U), `evt_${++eventCount}`, "cus_5777"));
  const got = await license(U_UP, secretFor(U));
  assert.equal(got.status, 200);
  assert.ok(verifies(got.body.token, `ramp:${U}:${LIFETIME_UNTIL}`));
  assert.equal(licenseFor(U_UP)?.until, LIFETIME_UNTIL);
  const co = await fetch(`${base}/checkout`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Warmth-Secret": secretFor(U) },
    body: JSON.stringify({ install_id: U_UP }),
  });
  assert.equal(co.status, 409);
  assert.equal((await co.json()).error, "already licensed");
  app.revokeLicense(U_UP);
  assert.equal((await license(U_UP, secretFor(U))).status, 410);
});

await check("one-time purchase unlocks through 9999-12-31, seats inherit, refund revokes", async () => {
  const P1 = "61111111-1111-4111-8111-111111111111";
  const P2 = "62222222-2222-4222-8222-222222222222";
  const p1Secret = secretFor(P1);
  const p2Secret = secretFor(P2);

  const co = await checkout(P1, p1Secret);
  assert.equal(co.status, 200);
  const params = created.at(-1);
  assert.equal(params.mode, "payment");
  assert.equal(params.customer_creation, "always");
  assert.equal(params.metadata.install_id, P1);
  assert.equal(params.metadata.secret_hash, sha(p1Secret));
  assert.equal(params.payment_intent_data.metadata.install_id, P1);
  assert.equal(params.payment_intent_data.metadata.secret_hash, sha(p1Secret));

  const session = {
    id: "cs_lifetime_1",
    mode: "payment",
    status: "complete",
    payment_status: "paid",
    client_reference_id: P1,
    payment_intent: "pi_lifetime_1",
    customer: "cus_lifetime_1",
    metadata: { install_id: P1, secret_hash: sha(p1Secret) },
  };
  checkoutSessions.cs_lifetime_1 = session;
  const completedEvent = eventObject(
    "evt_lifetime_1",
    "checkout.session.completed",
    checkoutSessionObject("cs_lifetime_1", session),
  );
  const responses = await Promise.all([
    webhookResponse(completedEvent),
    webhookResponse(completedEvent),
  ]);
  const statuses = responses.map((r) => r.status).sort((a, b) => a - b);
  assert.ok(
    statuses[0] === 200 && (statuses[1] === 200 || statuses[1] === 503),
    `unexpected concurrent webhook statuses: ${statuses.join(",")}`,
  );

  const got = await license(P1, p1Secret);
  assert.equal(got.status, 200);
  assert.equal(got.body.until, LIFETIME_UNTIL);
  assert.ok(verifies(got.body.token, `ramp:${P1}:${LIFETIME_UNTIL}`));

  const dup = await checkout(P1, p1Secret);
  assert.equal(dup.status, 409);
  assert.equal(dup.body.error, "already licensed");
  assert.equal(dup.body.until, LIFETIME_UNTIL);
  assert.equal(dup.body.url, null);

  const success = await fetch(`${base}/success?session_id=cs_lifetime_1`, { redirect: "manual" });
  assert.equal(success.status, 302);
  assert.ok(success.headers.get("location").startsWith("warmth://license?token="));
  const successAgain = await fetch(`${base}/success?session_id=cs_lifetime_1`, { redirect: "manual" });
  assert.equal(successAgain.status, 202);

  const minted = await seats("/seats/code", P1, p1Secret);
  assert.equal(minted.status, 200);
  const joined = await seats("/seats", P2, p2Secret, { code: minted.body.code });
  assert.equal(joined.status, 200);
  assert.equal(joined.body.until, LIFETIME_UNTIL);
  assert.ok(verifies(joined.body.token, `ramp:${P2}:${LIFETIME_UNTIL}`));

  // Partial refund does NOT revoke.
  await webhook(refundedEvent("pi_lifetime_1", P1, { amount: 2000, refunded: 500 }));
  assert.equal((await license(P1, p1Secret)).status, 200);
  assert.equal((await license(P2, p2Secret)).status, 200);

  // Full refund revokes payer (410) and deactivates seat (410).
  await webhook(refundedEvent("pi_lifetime_1", P1, { amount: 2000, refunded: 2000 }));
  assert.equal((await license(P1, p1Secret)).status, 410);
  assert.equal((await license(P2, p2Secret)).status, 410);
});

await check("duplicate one-time payment on claimed install triggers automatic refund", async () => {
  const Q1 = "71111111-1111-4111-8111-111111111111";
  const ownerSecret = secretFor(Q1);
  const dupSecret = "9".repeat(64);
  await webhook(sessionPaidEvent(Q1, "cs_dup_owner", "pi_dup_owner", ownerSecret, "evt_dup_owner"));
  assert.equal((await license(Q1, ownerSecret)).status, 200);

  const logged = await capturingErrors(() =>
    webhook(sessionPaidEvent(Q1, "cs_dup_second", "pi_dup_second", dupSecret, "evt_dup_second")),
  );
  assert.ok(logged.some((line) => line.startsWith("MISMATCHED-PURCHASE")));
  assert.ok(effects("refund").some(([, target]) => target === "pi_dup_second"));
  assert.equal((await license(Q1, ownerSecret)).status, 200);
  assert.equal((await license(Q1, dupSecret)).status, 409);
  const heldAfter = (storeOf().held || []).find((item) => item.subscription === "pi_dup_second");
  assert.equal(heldAfter?.status, "refunded");
});

await check("refunding an unrelated payment_intent does not revoke a newer active license", async () => {
  const R1 = "81111111-1111-4111-8111-111111111111";
  const r1Secret = secretFor(R1);
  await webhook(sessionPaidEvent(R1, "cs_active_r1", "pi_active_r1", r1Secret, "evt_active_r1"));
  assert.equal((await license(R1, r1Secret)).status, 200);

  await webhook(refundedEvent("pi_old_unrelated", R1));
  assert.equal((await license(R1, r1Secret)).status, 200);
});

await check("charge.refunded revokes a one-time purchase keyed by session id", async () => {
  const T1 = "91111111-1111-4111-8111-111111111111";
  const t1Secret = secretFor(T1);
  await webhook(sessionPaidEvent(T1, "cs_no_pi_s1", null, t1Secret, "evt_no_pi_s1"));
  assert.equal((await license(T1, t1Secret)).status, 200);

  await webhook(refundedEvent("pi_arrived_later_s1", T1));
  assert.equal((await license(T1, t1Secret)).status, 410);
});

await check("refunding a held pi_ does not revoke a victim's cs_-keyed license", async () => {
  const V = "10000000-0000-4000-8000-0000000000a1";
  const victimSec = secretFor(V);
  const attackerSec = "a".repeat(64);
  await webhook(sessionPaidEvent(V, "cs_victim_only", null, victimSec, "evt_victim_only"));
  assert.equal((await license(V, victimSec)).status, 200);

  await capturingErrors(() =>
    webhook(sessionPaidEvent(V, "cs_attacker_held", "pi_attacker_held", attackerSec, "evt_attacker_held")),
  );
  await webhook(refundedEvent("pi_attacker_held", V));
  assert.equal((await license(V, victimSec)).status, 200);
  assert.equal((await license(V, victimSec)).body.until, LIFETIME_UNTIL);
});

await check("rate limiter returns 429 with Retry-After and trustProxy isolates IPs", async () => {
  const limited = app.listen(0, fake, {
    rateLimit: { max: 2, windowMs: 60_000 },
    trustProxy: true,
  });
  await new Promise((resolve) => limited.once("listening", resolve));
  const limitedBase = `http://127.0.0.1:${limited.address().port}`;
  try {
    const reqFor = (ip) =>
      fetch(`${limitedBase}/checkout`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-Forwarded-For": ip,
          "X-Warmth-Secret": "1".repeat(64),
        },
        body: JSON.stringify({ install_id: "10000000-0000-4000-8000-0000000000b1" }),
      });
    assert.notEqual((await reqFor("203.0.113.1")).status, 429);
    assert.notEqual((await reqFor("198.51.100.1, 203.0.113.1")).status, 429);
    const blocked = await reqFor("198.51.100.2, 203.0.113.1");
    assert.equal(blocked.status, 429);
    assert.ok(Number(blocked.headers.get("retry-after")) >= 1);
    assert.notEqual((await reqFor("198.51.100.3, 203.0.113.2")).status, 429);
  } finally {
    limited.close();
  }
});

await check("trustProxy hop count picks client IP behind multiple proxies", async () => {
  const limited = app.listen(0, fake, {
    rateLimit: { max: 1, windowMs: 60_000 },
    trustProxy: 2,
  });
  await new Promise((resolve) => limited.once("listening", resolve));
  const limitedBase = `http://127.0.0.1:${limited.address().port}`;
  try {
    const reqFor = (xff) =>
      fetch(`${limitedBase}/checkout`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-Forwarded-For": xff,
          "X-Warmth-Secret": "1".repeat(64),
        },
        body: JSON.stringify({ install_id: "10000000-0000-4000-8000-0000000000b2" }),
      });
    assert.notEqual((await reqFor("198.51.100.10, 10.0.0.1")).status, 429);
    assert.equal((await reqFor("198.51.100.10, 10.0.0.2")).status, 429);
    assert.notEqual((await reqFor("198.51.100.11, 10.0.0.1")).status, 429);
  } finally {
    limited.close();
  }
});

await check("webhook accepts signed payloads larger than 64 KB", async () => {
  const large = JSON.stringify({
    id: "evt_large_payload_check",
    type: "charge.updated",
    data: { object: { padding: "x".repeat(80 * 1024) } },
  });
  const sig = hooks.generateTestHeaderString({
    payload: large,
    secret: process.env.STRIPE_WEBHOOK_SECRET,
  });
  const response = await fetch(`${base}/webhook`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "Stripe-Signature": sig },
    body: large,
  });
  assert.equal(response.status, 200);
});

await check("webhook rejects missing signature before buffering", async () => {
  const response = await fetch(`${base}/webhook`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: "{}",
  });
  assert.equal(response.status, 400);
});

await check("webhook rate limiter returns 429 with Retry-After", async () => {
  const limited = app.listen(0, fake, {
    rateLimit: { webhookMax: 2, windowMs: 60_000 },
  });
  await new Promise((resolve) => limited.once("listening", resolve));
  const limitedBase = `http://127.0.0.1:${limited.address().port}`;
  try {
    const sendHook = () =>
      fetch(`${limitedBase}/webhook`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: "{}",
      });
    assert.equal((await sendHook()).status, 400);
    assert.equal((await sendHook()).status, 400);
    const blocked = await sendHook();
    assert.equal(blocked.status, 429);
    assert.ok(Number(blocked.headers.get("retry-after")) >= 1);
  } finally {
    limited.close();
  }
});

await check("concurrent duplicate webhook while in-flight returns 503", async () => {
  let releaseRefund;
  let refundStarted;
  const startedPromise = new Promise((resolve) => {
    refundStarted = resolve;
  });
  const gatePromise = new Promise((resolve) => {
    releaseRefund = resolve;
  });
  const slowStripe = {
    webhooks: hooks,
    refunds: {
      create: async (params, opts) => {
        refundStarted();
        await gatePromise;
        return fake.refunds.create(params, opts);
      },
    },
  };
  const slowServer = app.listen(0, slowStripe, { rateLimit: false });
  await new Promise((resolve) => slowServer.once("listening", resolve));
  const slowBase = `http://127.0.0.1:${slowServer.address().port}`;
  const sendTo = (event) => {
    const payload = JSON.stringify(event);
    const sig = hooks.generateTestHeaderString({
      payload,
      secret: process.env.STRIPE_WEBHOOK_SECRET,
    });
    return fetch(`${slowBase}/webhook`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "Stripe-Signature": sig },
      body: payload,
    });
  };
  try {
    const W = "10000000-0000-4000-8000-0000000000c1";
    const ownerSec = secretFor(W);
    await webhook(sessionPaidEvent(W, "cs_inflight_owner", "pi_inflight_owner", ownerSec, "evt_inflight_owner"));
    const dupEvent = sessionPaidEvent(W, "cs_inflight_dup", "pi_inflight_dup", "b".repeat(64), "evt_inflight_dup");
    const first = capturingErrors(() => sendTo(dupEvent));
    await startedPromise;
    const second = await sendTo(dupEvent);
    assert.equal(second.status, 503);
    releaseRefund();
    await first;
    const after = await sendTo(dupEvent);
    assert.equal(after.status, 200);
  } finally {
    releaseRefund?.();
    slowServer.close();
  }
});

await check("grantLicense refreshes linked seats", async () => {
  const P = "10000000-0000-4000-8000-0000000000d1";
  const S = "10000000-0000-4000-8000-0000000000e1";
  const pSec = secretFor(P);
  const sSec = secretFor(S);
  await webhook(sessionPaidEvent(P, "cs_grant_payer", "pi_grant_payer", pSec, "evt_grant_payer"));
  editStore((store) => {
    store.installs[P].customer = "cus_grant_payer";
  });
  const postJson = async (path, body, sec) => {
    const res = await fetch(`${base}${path}`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Warmth-Secret": sec },
      body: JSON.stringify(body),
    });
    return { status: res.status, body: await res.json() };
  };
  const codeRes = await postJson("/seats/code", { install_id: P }, pSec);
  assert.equal(codeRes.status, 200);
  const joinRes = await postJson("/seats", { install_id: S, code: codeRes.body.code }, sSec);
  assert.equal(joinRes.status, 200);
  editStore((store) => {
    store.installs[P].until = "2026-06-01";
    store.installs[P].periods = { "": "2026-06-01" };
    store.installs[S].until = "2026-06-01";
  });
  const granted = app.grantLicense(P, "2027-06-01", { keepSecret: true });
  assert.ok(granted);
  assert.equal(storeOf().installs[S].until, "2027-06-01");
});

await check("held purchase with missing stripe alerts and fails instead of marking seen", async () => {
  const noStripeServer = app.listen(0, null, { rateLimit: false });
  await new Promise((resolve) => noStripeServer.once("listening", resolve));
  const noStripeBase = `http://127.0.0.1:${noStripeServer.address().port}`;
  try {
    const N = "10000000-0000-4000-8000-0000000000f1";
    const ownerSec = secretFor(N);
    await webhook(sessionPaidEvent(N, "cs_nostripe_owner", "pi_nostripe_owner", ownerSec, "evt_nostripe_owner"));
    const ev = sessionPaidEvent(N, "cs_nostripe_held", "pi_nostripe_held", "c".repeat(64), "evt_nostripe_held");
    const payload = JSON.stringify(ev);
    const sig = hooks.generateTestHeaderString({
      payload,
      secret: process.env.STRIPE_WEBHOOK_SECRET,
    });
    let res;
    await capturingErrors(async () => {
      res = await fetch(`${noStripeBase}/webhook`, {
        method: "POST",
        headers: { "Content-Type": "application/json", "Stripe-Signature": sig },
        body: payload,
      });
    });
    assert.equal(res.status, 500);
    assert.ok(!Object.hasOwn(storeOf().events || {}, "evt_nostripe_held"));
    const alerts = app.listAlerts().filter((a) => a.session === "cs_nostripe_held");
    assert.ok(alerts.some((a) => a.kind === "MISMATCHED-PURCHASE"));
    assert.ok(alerts.some((a) => a.kind === "REFUND-FAILED"));
  } finally {
    noStripeServer.close();
  }
});

await check("GET /health reports 200 when healthy and 503 when key is missing", async () => {
  const ok = await fetch(`${base}/health`);
  assert.equal(ok.status, 200);
  assert.deepEqual(await ok.json(), { ok: true });

  const prevKey = process.env.WARMTH_LICENSE_KEY;
  process.env.WARMTH_LICENSE_KEY = "/nonexistent/warmth-health-check.pem";
  try {
    let bad;
    await capturingErrors(async () => {
      bad = await fetch(`${base}/health`);
    });
    assert.equal(bad.status, 503);
    assert.deepEqual(await bad.json(), { ok: false });
  } finally {
    if (prevKey === undefined) {
      delete process.env.WARMTH_LICENSE_KEY;
    } else {
      process.env.WARMTH_LICENSE_KEY = prevKey;
    }
  }
});

await check("inline Ed25519 PEM works via WARMTH_LICENSE_KEY_PEM and WARMTH_LICENSE_KEY", async () => {
  const prevKey = process.env.WARMTH_LICENSE_KEY;
  const prevPem = process.env.WARMTH_LICENSE_KEY_PEM;
  const pem = privateKey.export({ type: "pkcs8", format: "pem" });
  const escapedPem = pem.replace(/\n/g, "\\n");
  try {
    process.env.WARMTH_LICENSE_KEY = "/nonexistent/ignored-when-pem-set.pem";
    process.env.WARMTH_LICENSE_KEY_PEM = escapedPem;
    assert.equal((await fetch(`${base}/health`)).status, 200);
    const token = signRamp(A, "2026-12-31");
    const [payloadB64, sigB64] = token.split(".");
    assert.equal(
      verify(null, Buffer.from(payloadB64, "base64"), publicKey, Buffer.from(sigB64, "base64")),
      true,
    );

    process.env.WARMTH_LICENSE_KEY_PEM = "not-a-valid-pem";
    let bad;
    await capturingErrors(async () => {
      bad = await fetch(`${base}/health`);
    });
    assert.equal(bad.status, 503);

    delete process.env.WARMTH_LICENSE_KEY_PEM;
    process.env.WARMTH_LICENSE_KEY = pem;
    assert.equal((await fetch(`${base}/health`)).status, 200);
  } finally {
    if (prevKey === undefined) {
      delete process.env.WARMTH_LICENSE_KEY;
    } else {
      process.env.WARMTH_LICENSE_KEY = prevKey;
    }
    if (prevPem === undefined) {
      delete process.env.WARMTH_LICENSE_KEY_PEM;
    } else {
      process.env.WARMTH_LICENSE_KEY_PEM = prevPem;
    }
  }
});

await check("revoked install is refused checkout and in-flight payment is held and refunded", async () => {
  const RV = "96666666-6666-4666-8666-666666666666";
  const rvSecret = secretFor(RV);
  await buyPayment(RV, rvSecret, "cs_rv1", "pi_rv1", "cus_rv1");
  await webhook(refundedEvent("pi_rv1", RV));
  assert.equal((await license(RV, rvSecret)).status, 410);

  const co = await checkout(RV, rvSecret);
  assert.equal(co.status, 409);

  await capturingErrors(() =>
    webhook(sessionPaidEvent(RV, "cs_rv2", "pi_rv2", rvSecret, "evt_rv2", "cus_rv1")),
  );
  assert.ok(effects("refund").some(([, target]) => target === "pi_rv2"));
  assert.equal(storeOf().installs[RV].active, false);
  assert.equal((await license(RV, rvSecret)).status, 410);
});

await check("former seat Mac buying its own license does not keep a phantom grant after refund", async () => {
  const FP = "92222222-2222-4222-8222-222222222222";
  const FS = "93333333-3333-4333-8333-333333333333";
  const fpSecret = secretFor(FP);
  const fsSecret = secretFor(FS);
  await buyPayment(FP, fpSecret, "cs_fp1", "pi_fp1", "cus_fp1");
  const minted = await seats("/seats/code", FP, fpSecret);
  const joined = await seats("/seats", FS, fsSecret, { code: minted.body.code });
  assert.equal(joined.status, 200);

  await webhook(refundedEvent("pi_fp1", FP));
  assert.equal((await license(FS, fsSecret)).status, 410);

  await buyPayment(FS, fsSecret, "cs_fs1", "pi_fs1", "cus_fs1");
  assert.equal((await license(FS, fsSecret)).status, 200);
  assert.equal(storeOf().installs[FS].periods[""], undefined);

  await webhook(refundedEvent("pi_fs1", FS));
  assert.equal((await license(FS, fsSecret)).status, 410);
});

await check("grantLicense on a former seat Mac uses the requested date and clears seat fields", async () => {
  const GP = "94444444-4444-4444-8444-444444444444";
  const GS = "95555555-5555-4555-8555-555555555555";
  const gpSecret = secretFor(GP);
  const gsSecret = secretFor(GS);
  await buyPayment(GP, gpSecret, "cs_gp1", "pi_gp1", "cus_gp1");
  const minted = await seats("/seats/code", GP, gpSecret);
  await seats("/seats", GS, gsSecret, { code: minted.body.code });

  const granted = app.grantLicense(GS, "2027-06-01", { keepSecret: true });
  assert.equal(granted.until, "2027-06-01");
  assert.equal(granted.seat, undefined);
  assert.equal(granted.customer, undefined);
  assert.equal(granted.periods[""], "2027-06-01");
});

await check("out-of-order charge.refunded before checkout.session.completed blocks license", async () => {
  const OO = "97777777-7777-4777-8777-777777777777";
  const ooSecret = secretFor(OO);
  await webhook(refundedEvent("pi_oo1", OO));
  await webhook(sessionPaidEvent(OO, "cs_oo1", "pi_oo1", ooSecret, "evt_oo1", "cus_oo1"));
  assert.equal((await license(OO, ooSecret)).status, 204);
});

await check("invalid seat requests do not rewrite the store", async () => {
  const { statSync } = await import("node:fs");
  const storePath = process.env.WARMTH_LICENSE_STORE;
  const before = statSync(storePath, { bigint: true });
  const badMint = await seats("/seats/code", "98888888-8888-4888-8888-888888888888", secretFor("98888888-8888-4888-8888-888888888888"));
  assert.equal(badMint.status, 204);
  const badRedeem = await seats("/seats", "98888888-8888-4888-8888-888888888888", secretFor("98888888-8888-4888-8888-888888888888"), { code: "0000000000" });
  assert.equal(badRedeem.status, 404);
  const after = statSync(storePath, { bigint: true });
  assert.equal(after.ino, before.ino);
  assert.equal(after.mtimeNs, before.mtimeNs);
});

await check("stale lock is recovered and removed after write", async () => {
  const storePath = process.env.WARMTH_LICENSE_STORE;
  const lockPath = `${storePath}.lock`;
  mkdirSync(lockPath, { recursive: true });
  writeFileSync(join(lockPath, "owner"), "stale-owner");
  const past = new Date(Date.now() - 35_000);
  utimesSync(lockPath, past, past);
  const id = "99999999-9999-4999-8999-999999999999";
  app.saveLicense(id, { active: false, secret_hash: "0".repeat(64) });
  assert.equal(existsSync(lockPath), false);
});

await check("204 response omits Content-Length header", async () => {
  const id = "d0000000-0000-4000-8000-000000000001";
  const res = await fetch(`${base}/license`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Warmth-Secret": secretFor(id) },
    body: JSON.stringify({ install_id: id }),
  });
  assert.equal(res.status, 204);
  assert.equal(res.headers.get("content-length"), null);
});

await check("checkout.session.async_payment_succeeded unlocks the install", async () => {
  const AP = "d0000000-0000-4000-8000-000000000002";
  const apSecret = secretFor(AP);
  const event = {
    id: "evt_async_paid_1",
    type: "checkout.session.async_payment_succeeded",
    data: {
      object: {
        id: "cs_async_1",
        payment_intent: "pi_async_1",
        customer: "cus_async_1",
        payment_status: "paid",
        client_reference_id: AP,
        metadata: {
          install_id: AP,
          secret_hash: app.secretHash(apSecret),
        },
      },
    },
  };
  await webhook(event);
  assert.equal((await license(AP, apSecret)).status, 200);
});

await check("unrevokeLicense clears revoked flag so refunded install can repurchase", async () => {
  const UR = "d0000000-0000-4000-8000-000000000003";
  const urSecret = secretFor(UR);
  await buyPayment(UR, urSecret, "cs_ur1", "pi_ur1", "cus_ur1");
  await webhook(refundedEvent("pi_ur1", UR));
  assert.equal((await checkout(UR, urSecret)).status, 409);
  const restored = app.unrevokeLicense(UR);
  assert.equal(restored.revoked, false);
  assert.equal((await checkout(UR, urSecret)).status, 200);
});

await check("charge.dispute.created revokes lifetime license and its seats", async () => {
  const DP = "d0000000-0000-4000-8000-000000000004";
  const DS = "d0000000-0000-4000-8000-000000000005";
  const dpSecret = secretFor(DP);
  const dsSecret = secretFor(DS);
  await buyPayment(DP, dpSecret, "cs_dp1", "pi_dp1", "cus_dp1");
  const code = await seats("/seats/code", DP, dpSecret);
  await seats("/seats", DS, dsSecret, { code: code.body.code });
  assert.equal((await license(DS, dsSecret)).status, 200);
  await capturingErrors(async () => {
    await webhook({
      id: "evt_dispute_1",
      type: "charge.dispute.created",
      data: { object: { id: "dp_1", payment_intent: "pi_dp1", metadata: { install_id: DP } } },
    });
  });
  assert.equal((await license(DP, dpSecret)).status, 410);
  assert.equal((await license(DS, dsSecret)).status, 410);
});

await check("duplicate checkout on already-licensed install refunds second payment and preserves seats", async () => {
  const DC = "d0000000-0000-4000-8000-000000000006";
  const DCS = "d0000000-0000-4000-8000-000000000007";
  const dcSecret = secretFor(DC);
  const dcsSecret = secretFor(DCS);
  await buyPayment(DC, dcSecret, "cs_dc1", "pi_dc1", "cus_dc1");
  const code = await seats("/seats/code", DC, dcSecret);
  await seats("/seats", DCS, dcsSecret, { code: code.body.code });
  await capturingErrors(async () => {
    await webhook(sessionPaidEvent(DC, "cs_dc2", "pi_dc2", dcSecret, "evt_dc2", "cus_dc2"));
  });
  assert.ok(effects("refund").some(([, target]) => target === "pi_dc2"));
  assert.equal(storeOf().installs[DC].customer, "cus_dc1");
  assert.equal((await license(DCS, dcsSecret)).status, 200);
});

await check("unrevokeLicense restores active on a manually revoked payer and its seats", async () => {
  const UP = "d0000000-0000-4000-8000-000000000010";
  const US = "d0000000-0000-4000-8000-000000000011";
  const upSecret = secretFor(UP);
  const usSecret = secretFor(US);
  await buyPayment(UP, upSecret, "cs_up1", "pi_up1", "cus_up1");
  const code = await seats("/seats/code", UP, upSecret);
  await seats("/seats", US, usSecret, { code: code.body.code });
  app.revokeLicense(UP);
  assert.equal((await license(UP, upSecret)).status, 410);
  assert.equal((await license(US, usSecret)).status, 410);
  const restored = app.unrevokeLicense(UP);
  assert.equal(restored.revoked, false);
  assert.equal(restored.active, true);
  assert.equal((await license(UP, upSecret)).status, 200);
  assert.equal((await license(US, usSecret)).status, 200);
});

await check("expired dated grant does not block seat join or refund revocation", async () => {
  const EP = "d0000000-0000-4000-8000-000000000012";
  const EG = "d0000000-0000-4000-8000-000000000013";
  const epSecret = secretFor(EP);
  await buyPayment(EP, epSecret, "cs_ep1", "pi_ep1", "cus_ep1");
  const granted = app.grantLicense(EG, "2026-01-01");
  assert.equal((await license(EG, granted.secret)).status, 204);
  const minted = await seats("/seats/code", EP, epSecret);
  const joined = await seats("/seats", EG, granted.secret, { code: minted.body.code });
  assert.equal(joined.status, 200);
  assert.equal((await license(EG, granted.secret)).status, 200);

  const ER = "d0000000-0000-4000-8000-000000000014";
  const erGranted = app.grantLicense(ER, "2026-01-01");
  await buyPayment(ER, erGranted.secret, "cs_er1", "pi_er1", "cus_er1");
  assert.equal((await license(ER, erGranted.secret)).status, 200);
  await webhook(refundedEvent("pi_er1", ER));
  assert.equal(storeOf().installs[ER].revoked, true);
  assert.equal((await license(ER, erGranted.secret)).status, 410);
  assert.equal((await checkout(ER, erGranted.secret)).status, 409);
});

await check("POST /license returns newest held purchase entry when multiple exist", async () => {
  const MH = "d0000000-0000-4000-8000-000000000015";
  const mhSecret = secretFor(MH);
  editStore((store) => {
    store.held = Array.isArray(store.held) ? store.held : [];
    store.held.push(
      {
        subscription: "pi_mh_old",
        install: MH,
        session: "cs_mh_old",
        secret_hash: sha(mhSecret),
        customer: "cus_mh",
        at: Math.floor(Date.now() / 1000) - 60,
        status: "refunded",
      },
      {
        subscription: "pi_mh_new",
        install: MH,
        session: "cs_mh_new",
        secret_hash: sha(mhSecret),
        customer: "cus_mh",
        at: Math.floor(Date.now() / 1000),
        status: "pending",
      },
    );
  });
  const got = await license(MH, mhSecret);
  assert.equal(got.status, 409);
  assert.equal(got.body?.error, "pending");
});

await check("WARMTH_TRUST_CF_IP=1 isolates valid CF-Connecting-IP independently of trustProxy", async () => {
  const prev = process.env.WARMTH_TRUST_CF_IP;
  process.env.WARMTH_TRUST_CF_IP = "1";
  const limited = app.listen(0, fake, {
    rateLimit: { max: 1, windowMs: 60_000 },
    trustProxy: 0,
  });
  await new Promise((resolve) => limited.once("listening", resolve));
  const limitedBase = `http://127.0.0.1:${limited.address().port}`;
  try {
    const reqFor = (cfIp) =>
      fetch(`${limitedBase}/checkout`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "CF-Connecting-IP": cfIp,
          "X-Warmth-Secret": "1".repeat(64),
        },
        body: JSON.stringify({ install_id: "d0000000-0000-4000-8000-000000000016" }),
      });
    assert.notEqual((await reqFor("203.0.113.10")).status, 429);
    assert.equal((await reqFor("203.0.113.10")).status, 429);
    assert.notEqual((await reqFor("203.0.113.11")).status, 429);
    assert.notEqual((await reqFor("not-an-ip-1")).status, 429);
    assert.equal((await reqFor("not-an-ip-2")).status, 429);
  } finally {
    limited.close();
    if (prev === undefined) {
      delete process.env.WARMTH_TRUST_CF_IP;
    } else {
      process.env.WARMTH_TRUST_CF_IP = prev;
    }
  }
});

await check("POST /web-checkout opens Stripe Checkout and /web-success mints a single-use claim code", async () => {
  const W1 = "d0000000-0000-4000-8000-000000000020";
  const W2 = "d0000000-0000-4000-8000-000000000021";
  const w1Secret = secretFor(W1);
  const w2Secret = secretFor(W2);
  const started = await fetch(`${base}/web-checkout`, { method: "POST", redirect: "manual" });
  assert.equal(started.status, 303);
  assert.ok(started.headers.get("location").startsWith("https://checkout.stripe.com/"));
  const params = created.at(-1);
  assert.equal(params.mode, "payment");
  assert.equal(params.metadata.source, "web");
  assert.ok(params.success_url.includes("/web-success?session_id={CHECKOUT_SESSION_ID}"));

  checkoutSessions.cs_web1 = {
    id: "cs_web1",
    mode: "payment",
    status: "complete",
    payment_status: "paid",
    payment_intent: "pi_web1",
    customer: "cus_web1",
    metadata: { source: "web" },
  };
  const landed = await fetch(`${base}/web-success?session_id=cs_web1`, { redirect: "manual" });
  assert.equal(landed.status, 303);
  assert.equal(landed.headers.get("referrer-policy"), "no-referrer");
  const loc = landed.headers.get("location");
  const match = /^https:\/\/warmth\.jrmolina\.workers\.dev\/activated#code=([0-9a-f]{10})$/.exec(loc);
  assert.ok(match, `unexpected web-success location: ${loc}`);
  const code = match[1];
  assert.ok(!JSON.stringify(storeOf()).includes(code));

  const redeemed = await seats("/seats", W1, w1Secret, { code });
  assert.equal(redeemed.status, 200);
  assert.equal(redeemed.body.until, LIFETIME_UNTIL);
  assert.ok(verifies(redeemed.body.token, `ramp:${W1}:${LIFETIME_UNTIL}`));
  assert.equal((await license(W1, w1Secret)).status, 200);

  // Claimed Mac is the paying Mac and can add a 2nd Mac.
  const secondCode = await seats("/seats/code", W1, w1Secret);
  assert.equal(secondCode.status, 200);
  const secondMac = await seats("/seats", W2, w2Secret, { code: secondCode.body.code });
  assert.equal(secondMac.status, 200);

  // Code is single-use and /web-success reports already claimed.
  const reuse = await seats("/seats", "d0000000-0000-4000-8000-000000000022", secretFor("d0000000-0000-4000-8000-000000000022"), { code });
  assert.equal(reuse.status, 404);
  const again = await fetch(`${base}/web-success?session_id=cs_web1`, { redirect: "manual" });
  assert.equal(again.status, 303);
  assert.equal(again.headers.get("location"), "https://warmth.jrmolina.workers.dev/activated#status=claimed");

  // Refunding after claim revokes both the paying Mac and its linked seat.
  await webhook(refundedEvent("pi_web1", null));
  assert.equal((await license(W1, w1Secret)).status, 410);
  assert.equal((await license(W2, w2Secret)).status, 410);
});

await check("refunding an unclaimed web purchase revokes the claim code", async () => {
  const W3 = "d0000000-0000-4000-8000-000000000023";
  checkoutSessions.cs_web2 = {
    id: "cs_web2",
    mode: "payment",
    status: "complete",
    payment_status: "paid",
    payment_intent: "pi_web2",
    customer: "cus_web2",
    metadata: { source: "web" },
  };
  const landed = await fetch(`${base}/web-success?session_id=cs_web2`, { redirect: "manual" });
  const code = landed.headers.get("location").split("#code=")[1];
  await webhook(refundedEvent("pi_web2", null));
  const afterRefund = await seats("/seats", W3, secretFor(W3), { code });
  assert.equal(afterRefund.status, 404);
  const retry = await fetch(`${base}/web-success?session_id=cs_web2`, { redirect: "manual" });
  assert.equal(retry.headers.get("location"), "https://warmth.jrmolina.workers.dev/activated#status=revoked");
});

await check("POST /telemetry records daily anonymous counts and rejects unknown or invalid fields", async () => {
  const validBody = {
    app_version: "1.1.0",
    os_major: "26",
    schedule: "sunset",
    license_state: "trial",
    cli_installed: true,
    night_shift_ok: true,
  };
  const ok1 = await fetch(`${base}/telemetry`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(validBody),
  });
  assert.equal(ok1.status, 204);

  const ok2 = await fetch(`${base}/telemetry`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      ...validBody,
      schedule: "custom",
      license_state: "paid",
      cli_installed: false,
    }),
  });
  assert.equal(ok2.status, 204);

  // Rejects unknown fields like install_id, bad enum, wrong type, bad version, oversized payload.
  const badCases = [
    { ...validBody, install_id: A },
    { ...validBody, schedule: "always" },
    { ...validBody, license_state: "free" },
    { ...validBody, cli_installed: "yes" },
    { ...validBody, app_version: "1.0.0;rm -rf /" },
    { ...validBody, os_major: "13" },
  ];
  for (const payload of badCases) {
    const res = await fetch(`${base}/telemetry`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    });
    assert.equal(res.status, 400);
  }

  const tooBig = await fetch(`${base}/telemetry`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ ...validBody, pad: "x".repeat(1200) }),
  });
  assert.equal(tooBig.status, 413);

  const rawText = readFileSync(app.telemetryFile(), "utf8");
  assert.ok(!rawText.includes(A), "telemetry file never stores install_id");
  assert.ok(!rawText.includes("127.0.0.1"), "telemetry file never stores client IP");

  const summary = app.summarizeTelemetry(app.readTelemetry(), { days: 30 });
  assert.equal(summary.pings, 2);
  assert.equal(summary.schedule.sunset, 1);
  assert.equal(summary.schedule.custom, 1);
  assert.equal(summary.license_state.trial, 1);
  assert.equal(summary.license_state.paid, 1);
  assert.equal(summary.cli_installed.true, 1);
  assert.equal(summary.cli_installed.false, 1);
  assert.equal(summary.app_version["1.1.0"], 2);
  assert.equal(summary.os_major["26"], 2);
});

await check("SQLite store auto-migrates sibling licenses.json and persists ACID license operations", async () => {
  const kept = process.env.WARMTH_LICENSE_STORE;
  const sqDir = mkdtempSync(join(work, "sqlite-mig-"));
  const legacyJson = join(sqDir, "licenses.json");
  const sqPath = join(sqDir, "licenses.sqlite");
  const SQ1 = "e0000000-0000-4000-8000-000000000001";
  const SQ2 = "e0000000-0000-4000-8000-000000000002";
  const sq1Secret = secretFor(SQ1);
  writeFileSync(
    legacyJson,
    JSON.stringify({
      installs: {
        [SQ1]: {
          until: LIFETIME_UNTIL,
          active: true,
          token: signRamp(SQ1, LIFETIME_UNTIL),
          secret_hash: app.secretHash(sq1Secret),
          secret_source: "purchase",
        },
      },
      events: { evt_legacy_1: 1_800_000_000 },
    }),
  );
  try {
    process.env.WARMTH_LICENSE_STORE = sqPath;
    assert.equal(app.isSqliteStore(sqPath), true);
    const migrated = app.licenseFor(SQ1);
    assert.equal(migrated?.until, LIFETIME_UNTIL);
    assert.equal(migrated?.active, true);
    assert.equal(app.eventSeen("evt_legacy_1"), true);
    assert.equal(existsSync(sqPath), true);

    const granted = app.grantLicense(SQ2, "2028-12-31");
    assert.equal(granted.until, "2028-12-31");
    assert.equal((await license(SQ2, granted.secret)).status, 200);
    assert.equal((await license(SQ1, sq1Secret)).status, 200);
  } finally {
    app.closeSqliteStore(sqPath);
    process.env.WARMTH_LICENSE_STORE = kept;
  }
});

await check("daily encrypted backups encrypt with AES-256-GCM, reject tampering, prune old files, and restore cleanly", async () => {
  const keptStore = process.env.WARMTH_LICENSE_STORE;
  const keptKey = process.env.WARMTH_BACKUP_KEY;
  const keptDir = process.env.WARMTH_BACKUP_DIR;
  const bkWork = mkdtempSync(join(work, "backup-"));
  const bkStore = join(bkWork, "licenses.sqlite");
  const bkDir = join(bkWork, "backups");
  const key = app.generateBackupKey();
  const wrongKey = app.generateBackupKey();
  const BK1 = "f0000000-0000-4000-8000-000000000001";
  try {
    process.env.WARMTH_LICENSE_STORE = bkStore;
    process.env.WARMTH_BACKUP_KEY = key;
    process.env.WARMTH_BACKUP_DIR = bkDir;

    const granted = app.grantLicense(BK1, "2029-01-01");
    const created1 = await app.createEncryptedBackup({ day: "2026-12-26", retentionDays: 2, pushOffsite: false });
    const created2 = await app.createEncryptedBackup({ day: "2026-12-27", retentionDays: 2, pushOffsite: false });
    const created3 = await app.createEncryptedBackup({ day: "2026-12-28", retentionDays: 2, pushOffsite: false });
    assert.equal(created3.installs, 1);
    assert.equal(created3.pruned, 1);
    assert.equal(existsSync(created1.path), false, "oldest backup pruned beyond retention");
    assert.equal(existsSync(created2.path), true);
    assert.equal(existsSync(created3.path), true);

    // Ciphertext must not leak plaintext install ID.
    const cipherBuf = readFileSync(created3.path);
    assert.equal(cipherBuf.toString("latin1").includes(BK1), false, "encrypted backup hides install ID");

    // Verify succeeds with right key and fails with wrong key or tampered bytes.
    const verified = app.verifyEncryptedBackup(created3.path, { key });
    assert.equal(verified.installs, 1);
    assert.equal(verified.store_kind, "sqlite");
    assert.throws(() => app.verifyEncryptedBackup(created3.path, { key: wrongKey }), /wrong key or tampered/);
    const tamperedPath = join(bkWork, "tampered.wmbak");
    const tampered = Buffer.from(cipherBuf);
    tampered[tampered.length - 1] ^= 0xff;
    writeFileSync(tamperedPath, tampered);
    assert.throws(() => app.verifyEncryptedBackup(tamperedPath, { key }), /wrong key or tampered/);

    // Restore refuses non-empty live store without --force, succeeds with --force or fresh store.
    assert.throws(() => app.restoreEncryptedBackup(created3.path, { key, force: false }), /--force/);

    const freshStore = join(bkWork, "restored.sqlite");
    process.env.WARMTH_LICENSE_STORE = freshStore;
    const restored = app.restoreEncryptedBackup(created3.path, { key, force: false });
    assert.equal(restored.installs, 1);
    assert.equal((await license(BK1, granted.secret)).status, 200);
    app.closeSqliteStore(freshStore);
  } finally {
    app.closeSqliteStore(bkStore);
    process.env.WARMTH_LICENSE_STORE = keptStore;
    if (keptKey === undefined) delete process.env.WARMTH_BACKUP_KEY;
    else process.env.WARMTH_BACKUP_KEY = keptKey;
    if (keptDir === undefined) delete process.env.WARMTH_BACKUP_DIR;
    else process.env.WARMTH_BACKUP_DIR = keptDir;
  }
});

server.close();
console.log(`server ok (${passed} checks)`);
