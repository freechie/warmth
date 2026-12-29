import { accessSync, constants } from "node:fs";
import { createServer } from "node:http";
import { isIP } from "node:net";
import { dirname } from "node:path";
import Stripe from "stripe";
import {
  idPattern,
  publicBase,
  storeFile,
  stripeApiVersion,
  stripeClient,
  warnApiVersion,
  webOrigin,
} from "./lib/config.js";
import {
  eventSeen,
  heldEntry,
  heldReply,
  idOf,
  licenseFor,
  liveLicense,
  mintSeatCodeAsync,
  noteEventAsync,
  redeemSeatAsync,
  rowClaimed,
  takeSuccessDelivery,
} from "./lib/licenses.js";
import { StoreError, readStoreReadonly } from "./lib/store.js";
import {
  issueWebClaimCodeAsync,
  onChargeDisputed,
  onChargeRefunded,
  onSessionCompleted,
} from "./lib/stripe.js";
import {
  loadSigningKey,
  sameHash,
  secretHash,
  serverTimeToken,
} from "./lib/tokens.js";
import {
  recordTelemetryAsync,
  validateTelemetryPayload,
} from "./lib/telemetry.js";

export {
  LIFETIME_UNTIL,
  envPath,
  licenseKeyPath,
  loadEnv,
  publicBase,
  stripeApiVersion,
  stripeClient,
  webOrigin,
} from "./lib/config.js";
export {
  secretHash,
  serverTimeToken,
  signRamp,
  signTime,
  timeCeiling,
  timeFloor,
  tokenPayload,
  useClockForTests,
  utcDate,
} from "./lib/tokens.js";
export {
  alertsFile,
  closeAllSqliteStores,
  closeSqliteStore,
  flushAlerts,
  isSqliteStore,
  listAlerts,
} from "./lib/store.js";
export {
  backupDir,
  createEncryptedBackup,
  decryptBackupBuffer,
  encryptBackupBuffer,
  generateBackupKey,
  restoreEncryptedBackup,
  startDailyBackupScheduler,
  verifyEncryptedBackup,
} from "./lib/backup.js";
export {
  readTelemetry,
  summarizeTelemetry,
  telemetryFile,
  validateTelemetryPayload,
} from "./lib/telemetry.js";
export {
  eventSeen,
  grantLicense,
  licenseFor,
  rebindLicense,
  rememberPaid,
  resetSecret,
  revokeLicense,
  saveLicense,
  unrevokeLicense,
} from "./lib/licenses.js";
export {
  drainInFlight,
  onChargeDisputed,
  onChargeRefunded,
  onSessionCompleted,
} from "./lib/stripe.js";

const DEFAULT_MAX_BODY_BYTES = 65_536;
const TELEMETRY_MAX_BODY_BYTES = 1024;
const WEBHOOK_MAX_BODY_BYTES = 1024 * 1024;
const DEFAULT_RATE_LIMIT_MAX = 30;
const DEFAULT_TELEMETRY_RATE_LIMIT_MAX = 10;
const DEFAULT_LICENSE_RATE_LIMIT_MAX = 120;
const DEFAULT_WEBHOOK_RATE_LIMIT_MAX = 240;
const DEFAULT_RATE_LIMIT_WINDOW_MS = 60_000;
const DEFAULT_RATE_LIMIT_BUCKETS = 10_000;

let localWebhookStripe = null;
const inFlightEvents = new Set();

// Finding 11: errors are logged here and answered with a generic body.
function failure(error) {
  if (error?.statusCode === 400) {
    return [400, "bad request"];
  }
  if (error?.statusCode === 413) {
    return [413, "body too large"];
  }
  if (error instanceof StoreError) {
    return [503, "service unavailable"];
  }
  if (error?.type === "StripeSignatureVerificationError" || error instanceof SyntaxError) {
    return [400, "bad request"];
  }
  if (typeof error?.type === "string" && error.type.startsWith("Stripe")) {
    return [502, "payment service error"];
  }
  return [500, "internal error"];
}

function send(res, status, body, type, headers = {}) {
  if (res.writableEnded || res.destroyed) {
    return;
  }
  if (status === 204 || status === 304) {
    res.writeHead(status, {
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
      ...headers,
    });
    res.end();
    return;
  }
  const payload = body == null ? "" : typeof body === "string" ? body : JSON.stringify(body);
  res.writeHead(status, {
    "Content-Type": type || (body && typeof body !== "string" ? "application/json" : "text/plain"),
    "Content-Length": Buffer.byteLength(payload),
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
    ...headers,
  });
  res.end(payload);
}

function collect(req, maxBytes = DEFAULT_MAX_BODY_BYTES) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    let settled = false;
    const cleanup = () => {
      req.removeListener("data", onData);
      req.removeListener("end", onEnd);
      req.removeListener("error", fail);
      req.removeListener("aborted", onAbort);
      req.removeListener("close", onClose);
    };
    const fail = (error) => {
      if (settled) {
        return;
      }
      settled = true;
      cleanup();
      reject(error);
    };
    const onAbort = () => {
      fail(Object.assign(new Error("request aborted"), { statusCode: 400 }));
    };
    const onClose = () => {
      if (!req.complete) {
        onAbort();
      }
    };
    const onData = (chunk) => {
      size += chunk.length;
      if (size > maxBytes) {
        req.pause();
        fail(Object.assign(new Error("body too large"), { statusCode: 413 }));
        return;
      }
      chunks.push(chunk);
    };
    const onEnd = () => {
      if (settled) {
        return;
      }
      settled = true;
      cleanup();
      resolve(Buffer.concat(chunks));
    };
    req.on("data", onData);
    req.on("end", onEnd);
    req.on("error", fail);
    req.on("aborted", onAbort);
    req.on("close", onClose);
  });
}

function parseJsonObject(text) {
  const parsed = JSON.parse(text || "{}");
  if (parsed == null || typeof parsed !== "object" || Array.isArray(parsed)) {
    return null;
  }
  return parsed;
}

function createRateLimiter(config) {
  if (config === false || process.env.WARMTH_DISABLE_RATE_LIMIT === "1") {
    return () => ({ ok: true, retryAfter: 0 });
  }
  const max = config?.max ?? DEFAULT_RATE_LIMIT_MAX;
  const windowMs = config?.windowMs ?? DEFAULT_RATE_LIMIT_WINDOW_MS;
  const maxBuckets = config?.maxBuckets ?? DEFAULT_RATE_LIMIT_BUCKETS;
  const buckets = new Map();
  let ops = 0;
  const prune = (now) => {
    for (const [k, entry] of buckets) {
      if (entry.resetAt <= now) {
        buckets.delete(k);
      }
    }
  };
  return (key) => {
    const now = Date.now();
    ops += 1;
    if (ops % 256 === 0) {
      prune(now);
    }
    let entry = buckets.get(key);
    if (!entry || entry.resetAt <= now) {
      if (!entry && buckets.size >= maxBuckets) {
        prune(now);
        if (buckets.size >= maxBuckets) {
          let victim;
          for (const [k, existing] of buckets) {
            if (existing.count <= max) {
              victim = k;
              break;
            }
          }
          if (victim === undefined) {
            victim = buckets.keys().next().value;
          }
          if (victim !== undefined) {
            buckets.delete(victim);
          }
        }
      }
      entry = { count: 0, resetAt: now + windowMs };
      buckets.set(key, entry);
    }
    entry.count += 1;
    if (entry.count > max) {
      return { ok: false, retryAfter: Math.max(1, Math.ceil((entry.resetAt - now) / 1000)) };
    }
    return { ok: true, retryAfter: 0 };
  };
}

function parseProxyHops(value) {
  if (value === true) {
    return 1;
  }
  if (typeof value === "number" && Number.isInteger(value) && value > 0) {
    return value;
  }
  if (typeof value === "string" && /^[1-9]\d*$/.test(value)) {
    return Number(value);
  }
  return 0;
}

function clientAddress(req, proxyHops) {
  if (process.env.WARMTH_TRUST_CF_IP === "1") {
    const cf = req.headers["cf-connecting-ip"];
    if (typeof cf === "string") {
      const trimmed = cf.trim();
      if (trimmed && isIP(trimmed) !== 0) {
        return trimmed;
      }
    }
  }
  if (proxyHops > 0) {
    const xff = req.headers["x-forwarded-for"];
    if (typeof xff === "string" && xff.trim()) {
      const parts = xff
        .split(",")
        .map((part) => part.trim())
        .filter(Boolean);
      if (parts.length > 0) {
        return parts[Math.max(0, parts.length - proxyHops)];
      }
    }
  }
  return req.socket?.remoteAddress || "unknown";
}

export function createApp(
  stripe = stripeClient(),
  { hooks = null, rateLimit = undefined, trustProxy = undefined } = {},
) {
  const checkRate = createRateLimiter(rateLimit);
  const checkLicenseRate = createRateLimiter(
    rateLimit === false
      ? false
      : {
          max: rateLimit?.licenseMax ?? DEFAULT_LICENSE_RATE_LIMIT_MAX,
          windowMs: rateLimit?.windowMs ?? DEFAULT_RATE_LIMIT_WINDOW_MS,
          maxBuckets: rateLimit?.maxBuckets,
        },
  );
  const checkWebhookRate = createRateLimiter(
    rateLimit === false
      ? false
      : {
          max: rateLimit?.webhookMax ?? DEFAULT_WEBHOOK_RATE_LIMIT_MAX,
          windowMs: rateLimit?.windowMs ?? DEFAULT_RATE_LIMIT_WINDOW_MS,
          maxBuckets: rateLimit?.maxBuckets,
        },
  );
  const checkTelemetryRate = createRateLimiter(
    rateLimit === false
      ? false
      : {
          max: rateLimit?.telemetryMax ?? DEFAULT_TELEMETRY_RATE_LIMIT_MAX,
          windowMs: rateLimit?.windowMs ?? DEFAULT_RATE_LIMIT_WINDOW_MS,
          maxBuckets: rateLimit?.maxBuckets,
        },
  );
  const proxyHops = parseProxyHops(
    trustProxy === undefined ? process.env.WARMTH_TRUST_PROXY : trustProxy,
  );
  const server = createServer(async (req, res) => {
    try {
      let url;
      try {
        url = new URL(req.url, publicBase());
      } catch {
        send(res, 400, { error: "bad url" });
        return;
      }
      if (req.method === "GET" && url.pathname === "/health") {
        try {
          readStoreReadonly();
          loadSigningKey();
          try {
            accessSync(dirname(storeFile()), constants.W_OK);
          } catch (accessErr) {
            if (accessErr?.code !== "ENOENT") {
              throw accessErr;
            }
          }
          send(res, 200, { ok: true });
        } catch (error) {
          console.error("GET /health:", error);
          send(res, 503, { ok: false });
        }
        return;
      }
      const clientIp = clientAddress(req, proxyHops);
      if (req.method === "POST" && url.pathname === "/license") {
        const limit = checkLicenseRate(`${clientIp}:${url.pathname}`);
        if (!limit.ok) {
          send(res, 429, "", undefined, { "Retry-After": String(limit.retryAfter) });
          return;
        }
      }
      if (
        (req.method === "POST" &&
          (url.pathname === "/checkout" ||
            url.pathname === "/web-checkout" ||
            url.pathname === "/seats/code" ||
            url.pathname === "/seats")) ||
        (req.method === "GET" && (url.pathname === "/success" || url.pathname === "/web-success"))
      ) {
        const limit = checkRate(`${clientIp}:${url.pathname}`);
        if (!limit.ok) {
          const headers = { "Retry-After": String(limit.retryAfter) };
          if (req.method === "GET" && (url.pathname === "/success" || url.pathname === "/web-success")) {
            send(res, 429, "rate limited", undefined, headers);
          } else {
            send(res, 429, { error: "rate limited" }, undefined, headers);
          }
          return;
        }
      }
      if (req.method === "POST" && url.pathname === "/web-checkout") {
        await collect(req, 4096);
        if (!stripe || !process.env.STRIPE_PRICE_ID) {
          send(res, 503, "checkout is not configured");
          return;
        }
        const session = await stripe.checkout.sessions.create({
          mode: "payment",
          customer_creation: "always",
          line_items: [{ price: process.env.STRIPE_PRICE_ID, quantity: 1 }],
          success_url: `${publicBase()}/web-success?session_id={CHECKOUT_SESSION_ID}`,
          cancel_url: `${webOrigin()}/#pro`,
          metadata: { source: "web" },
          payment_intent_data: {
            metadata: { source: "web" },
          },
        });
        res.writeHead(303, {
          Location: session.url,
          "Cache-Control": "no-store",
          "X-Content-Type-Options": "nosniff",
        });
        res.end();
        return;
      }
      if (req.method === "POST" && url.pathname === "/checkout") {
        const body = parseJsonObject((await collect(req)).toString("utf8"));
        if (!body) {
          send(res, 400, { error: "invalid body" });
          return;
        }
        if (typeof body.install_id !== "string" || !idPattern.test(body.install_id)) {
          send(res, 400, { error: "install_id" });
          return;
        }
        const installId = body.install_id.toLowerCase();
        const presented = secretHash(req.headers["x-warmth-secret"]);
        if (!presented) {
          send(res, 400, { error: "install secret" });
          return;
        }
        const stored = readStoreReadonly().installs[installId];
        if (stored && stored.revoked) {
          send(res, 409, { error: "contact support" });
          return;
        }
        const owned = Boolean(stored && sameHash(presented, stored.secret_hash));
        // v5 H1, v6 M1: an install whose row holds a secret (or is in use)
        // belongs to that secret. Anyone else is refused before any Stripe
        // call, with a reply that says nothing about it.
        if (stored && !owned && rowClaimed(stored, installId)) {
          send(res, 409, { error: "contact support" });
          return;
        }
        const existing = owned && liveLicense(stored, installId) ? stored : null;
        // v5 H1: an owned install with no license in force (lapsed, or after
        // reset-secret) buys again; its purchase attaches to its row.
        if (owned && existing) {
          send(res, 409, {
            error: "already licensed",
            until: existing.until,
            url: null,
          });
          return;
        }
        if (!stripe || !process.env.STRIPE_PRICE_ID) {
          send(res, 503, { error: "checkout is not configured" });
          return;
        }
        const session = await stripe.checkout.sessions.create({
          mode: "payment",
          customer_creation: "always",
          client_reference_id: installId,
          line_items: [{ price: process.env.STRIPE_PRICE_ID, quantity: 1 }],
          success_url: `${publicBase()}/success?session_id={CHECKOUT_SESSION_ID}`,
          cancel_url: `${publicBase()}/cancel`,
          metadata: { install_id: installId, secret_hash: presented },
          payment_intent_data: {
            metadata: { install_id: installId, secret_hash: presented },
          },
        });
        send(res, 200, { url: session.url });
        return;
      }

      // The license, only to the Mac holding the install's secret, sent in
      // a header with a POST (finding 10). There is no lookup by install id
      // alone, and no GET: install ids aren't secret.
      if (req.method === "POST" && url.pathname === "/license") {
        const body = parseJsonObject((await collect(req)).toString("utf8"));
        if (!body) {
          send(res, 400, "");
          return;
        }
        const rawInstallId = body.install_id || "";
        if (typeof rawInstallId !== "string" || !idPattern.test(rawInstallId)) {
          send(res, 400, "");
          return;
        }
        const installId = rawInstallId.toLowerCase();
        // Every reply, lapsed ones included, carries the signed server
        // time in a header: a 204 can't carry a body.
        const time = serverTimeToken(installId);
        const timed = time ? { "X-Warmth-Time": time } : {};
        const presented = secretHash(req.headers["x-warmth-secret"]);
        const store = readStoreReadonly();
        const stored = store.installs[installId];
        if (!presented || !stored || !sameHash(presented, stored.secret_hash)) {
          // Only the Mac whose purchase was held (it holds that secret) is
          // told; anyone else still gets a plain 204.
          const heldItems = Array.isArray(store.held) ? store.held : [];
          const held = presented
            ? heldItems.findLast(
                (entry) => entry.install === installId && sameHash(presented, entry.secret_hash),
              ) || null
            : null;
          if (held) {
            send(res, 409, heldReply(held), undefined, timed);
            return;
          }
          send(res, 204, "", undefined, timed);
          return;
        }
        if (stored.revoked || (stored.seat && !stored.active)) {
          send(res, 410, "", undefined, timed);
          return;
        }
        if (!liveLicense(stored, installId)) {
          send(res, 204, "", undefined, timed);
          return;
        }
        send(res, 200, { token: stored.token, until: stored.until }, undefined, timed);
        return;
      }

      if (req.method === "GET" && url.pathname === "/success") {
        if (!stripe) {
          send(res, 503, "checkout is not configured");
          return;
        }
        const sessionId = url.searchParams.get("session_id") || "";
        if (!/^[A-Za-z0-9_-]{1,255}$/.test(sessionId)) {
          send(res, 400, "invalid session_id");
          return;
        }
        const session = sessionId.startsWith("cs_")
          ? await stripe.checkout.sessions.retrieve(sessionId)
          : null;
        if (!session) {
          send(res, 400, "invalid session_id");
          return;
        }
        if (session.payment_status !== "paid") {
          send(res, 402, "payment is not complete");
          return;
        }
        const paidFor = idOf(session.payment_intent) || idOf(session.id);
        try {
          await onSessionCompleted(session, stripe, hooks);
        } catch (error) {
          // A held purchase whose refund is being retried is still answered.
          if (!(paidFor && heldEntry(paidFor))) {
            throw error;
          }
          console.error("GET /success: held purchase:", error?.message);
        }
        const heldNow = paidFor ? heldEntry(paidFor) : null;
        if (heldNow) {
          send(res, 409, heldReply(heldNow).message);
          return;
        }
        const installId = session.client_reference_id || session.metadata?.install_id || "";
        let row = idPattern.test(installId) ? licenseFor(installId) : null;
        // R1: only the license this checkout paid for.
        if (row && !(paidFor && Object.hasOwn(row.periods || {}, paidFor))) {
          row = null;
        }
        if (!row || !(await takeSuccessDelivery(session.id))) {
          send(res, 202, "payment received");
          return;
        }
        const token = encodeURIComponent(row.token);
        res.writeHead(302, {
          Location: `warmth://license?token=${token}`,
          "Cache-Control": "no-store",
          "X-Content-Type-Options": "nosniff",
        });
        res.end();
        return;
      }

      if (req.method === "GET" && url.pathname === "/web-success") {
        if (!stripe) {
          send(res, 503, "checkout is not configured");
          return;
        }
        const sessionId = url.searchParams.get("session_id") || "";
        if (!/^[A-Za-z0-9_-]{1,255}$/.test(sessionId) || !sessionId.startsWith("cs_")) {
          send(res, 400, "invalid session_id");
          return;
        }
        const session = await stripe.checkout.sessions.retrieve(sessionId);
        if (!session || session.metadata?.source !== "web") {
          send(res, 400, "invalid session_id");
          return;
        }
        const destBase = `${webOrigin()}/activated`;
        const redirect = (fragment) => {
          res.writeHead(303, {
            Location: `${destBase}#${fragment}`,
            "Cache-Control": "no-store",
            "Referrer-Policy": "no-referrer",
            "X-Content-Type-Options": "nosniff",
          });
          res.end();
        };
        if (session.payment_status !== "paid") {
          redirect("status=pending");
          return;
        }
        const result = await issueWebClaimCodeAsync(session);
        if (result.status === "ok") {
          redirect(`code=${result.code}`);
          return;
        }
        redirect(`status=${result.status}`);
        return;
      }

      // A code from a Mac that already holds the purchase. The new Mac
      // redeems it and gets its own token. The code is single-use and is
      // stored only as a hash.
      if (req.method === "POST" && (url.pathname === "/seats/code" || url.pathname === "/seats")) {
        const body = parseJsonObject((await collect(req)).toString("utf8"));
        if (!body) {
          send(res, 400, { error: "invalid body" });
          return;
        }
        const installId = body.install_id || "";
        if (typeof installId !== "string" || !idPattern.test(installId)) {
          send(res, 400, { error: "install_id" });
          return;
        }
        const presented = secretHash(req.headers["x-warmth-secret"]);
        if (!presented) {
          send(res, 204, "");
          return;
        }
        const result =
          url.pathname === "/seats/code"
            ? await mintSeatCodeAsync(installId, presented)
            : await redeemSeatAsync(installId, presented, body.code);
        if (!result || result.error === "secret" || result.error === "install_id") {
          send(res, 204, "");
          return;
        }
        if (result.error === "code") {
          send(res, 404, { error: "code" });
          return;
        }
        if (result.error) {
          const reply = { error: result.error };
          if (typeof result.cap === "number") {
            reply.cap = result.cap;
          }
          send(res, 409, reply);
          return;
        }
        if (result.code) {
          send(res, 200, { code: result.code, seats: result.seats, cap: result.cap });
          return;
        }
        send(res, 200, { token: result.token, until: result.until });
        return;
      }

      if (req.method === "POST" && url.pathname === "/telemetry") {
        const limit = checkTelemetryRate(`${clientIp}:${url.pathname}`);
        if (!limit.ok) {
          send(res, 429, { error: "rate limited" }, undefined, { "Retry-After": String(limit.retryAfter) });
          return;
        }
        const raw = parseJsonObject((await collect(req, TELEMETRY_MAX_BODY_BYTES)).toString("utf8"));
        const valid = validateTelemetryPayload(raw);
        if (!valid) {
          send(res, 400, { error: "invalid payload" });
          return;
        }
        await recordTelemetryAsync(valid);
        send(res, 204);
        return;
      }

      if (req.method === "GET" && url.pathname === "/account") {
        send(res, 200, "You can close this window.");
        return;
      }

      if (req.method === "GET" && url.pathname === "/cancel") {
        send(res, 200, "Checkout canceled.");
        return;
      }

      if (req.method === "POST" && url.pathname === "/webhook") {
        const limit = checkWebhookRate(`${clientIp}:${url.pathname}`);
        if (!limit.ok) {
          send(res, 429, { error: "rate limited" }, undefined, { "Retry-After": String(limit.retryAfter) });
          return;
        }
        const secret = process.env.STRIPE_WEBHOOK_SECRET;
        if (!secret) {
          send(res, 503, "webhook is not configured");
          return;
        }
        const signature = req.headers["stripe-signature"];
        if (typeof signature !== "string" || !signature) {
          send(res, 400, { error: "missing signature" });
          return;
        }
        const contentLength = Number(req.headers["content-length"]);
        if (Number.isFinite(contentLength) && contentLength > WEBHOOK_MAX_BODY_BYTES) {
          send(res, 413, { error: "payload too large" });
          return;
        }
        const payload = await collect(req, WEBHOOK_MAX_BODY_BYTES);
        if (!localWebhookStripe && !stripe) {
          localWebhookStripe = new Stripe("sk_test_local", { apiVersion: stripeApiVersion });
        }
        const webhookStripe = stripe || localWebhookStripe;
        const event = webhookStripe.webhooks.constructEvent(
          payload,
          signature,
          secret,
        );
        warnApiVersion(event.api_version);
        const eventId = typeof event.id === "string" ? event.id : null;
        if (eventId && eventSeen(eventId)) {
          send(res, 200, { received: true });
          return;
        }
        if (eventId && inFlightEvents.has(eventId)) {
          send(res, 503, { error: "in flight" });
          return;
        }
        const object = event.data?.object;
        if (!object || typeof object !== "object") {
          send(res, 400, { error: "invalid event" });
          return;
        }
        if (eventId) {
          inFlightEvents.add(eventId);
        }
        try {
          if (
            (event.type === "checkout.session.completed" && object.payment_status === "paid") ||
            event.type === "checkout.session.async_payment_succeeded"
          ) {
            await onSessionCompleted(object, stripe, hooks);
          } else if (event.type === "charge.refunded") {
            await onChargeRefunded(object);
          } else if (event.type === "charge.dispute.created") {
            await onChargeDisputed(object);
          }
          // Recorded only once handled, so a failure is retried by Stripe.
          if (eventId) {
            await noteEventAsync(eventId);
          }
        } finally {
          if (eventId) {
            inFlightEvents.delete(eventId);
          }
        }
        send(res, 200, { received: true });
        return;
      }

      send(res, 404, "");
    } catch (error) {
      const [status, message] = failure(error);
      if (status >= 500) {
        console.error(`${req.method} ${req.url?.split("?")[0]}:`, {
          name: error?.name,
          type: error?.type,
          code: error?.code,
          requestId: error?.requestId,
          message: error?.message,
        });
      }
      send(res, status, { error: message });
      if (status === 413) {
        req.destroy();
      }
    }
  });
  server.requestTimeout = 30000;
  server.headersTimeout = 15000;
  server.keepAliveTimeout = 5000;
  return server;
}

export function listen(port, stripe, options) {
  const server = createApp(stripe, options);
  server.listen(port, process.env.HOST || "127.0.0.1");
  return server;
}
