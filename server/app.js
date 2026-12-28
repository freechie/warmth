import { createHash, createPrivateKey, randomBytes, sign, timingSafeEqual } from "node:crypto";
import { createServer } from "node:http";
import { isIP } from "node:net";
import {
  accessSync,
  appendFileSync,
  closeSync,
  constants,
  fsyncSync,
  mkdirSync,
  openSync,
  readFileSync,
  renameSync,
  rmdirSync,
  rmSync,
  statSync,
  unlinkSync,
  writeFileSync,
  writeSync,
} from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import Stripe from "stripe";

const root = dirname(fileURLToPath(import.meta.url));
export const envPath = join(root, ".env");
function storeFile() {
  return process.env.WARMTH_LICENSE_STORE || join(root, "data", "licenses.json");
}
const idPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function loadEnv() {
  try {
    for (const line of readFileSync(envPath, "utf8").split(/\r?\n/)) {
      const match = line.match(/^([A-Z0-9_]+)=(.*)$/);
      if (match && process.env[match[1]] === undefined) {
        let value = match[2];
        if (
          value.length >= 2 &&
          ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")))
        ) {
          value = value.slice(1, -1);
        }
        process.env[match[1]] = value;
      }
    }
  } catch (error) {
    if (error?.code !== "ENOENT") {
      throw error;
    }
    // A missing .env is fine when the variables are already set.
  }
}

export function licenseKeyPath() {
  return (
    process.env.WARMTH_LICENSE_KEY ||
    join(process.env.HOME || homedir(), ".warmth", "license.pem")
  );
}

export function publicBase() {
  return (process.env.PUBLIC_BASE_URL || "http://127.0.0.1:8787").replace(
    /\/$/,
    "",
  );
}

export function webOrigin() {
  const raw = (process.env.WEB_ORIGIN || "https://warmth.jrmolina.workers.dev").trim();
  try {
    const parsed = new URL(raw);
    if (parsed.protocol === "https:" || parsed.protocol === "http:") {
      return parsed.origin;
    }
  } catch {}
  return "https://warmth.jrmolina.workers.dev";
}

// v8: every Stripe client is pinned to the API version this server was
// checked against in a Stripe sandbox (the shapes of invoices, payments
// and events differ between versions; test fixtures are captured from it).
// Changing it means re-running the sandbox check (README, "License server").
export const stripeApiVersion = "2026-03-25.dahlia";

// Events Stripe sends in another API version than the pinned one (an
// endpoint or listener created elsewhere) are still handled, and logged
// once per version so it gets fixed.
const warnedVersions = new Set();
function warnApiVersion(version) {
  if (typeof version !== "string" || version === stripeApiVersion || warnedVersions.has(version)) {
    return;
  }
  warnedVersions.add(version);
  console.error(
    `WEBHOOK-VERSION: event api_version ${version}, server pinned ${stripeApiVersion}; ` +
      "set the endpoint's API version to match",
  );
}

const STRIPE_TIMEOUT_MS = 15_000;

export function stripeClient() {
  const key = process.env.STRIPE_SECRET_KEY;
  if (!key) {
    return null;
  }
  const options = {
    apiVersion: stripeApiVersion,
    timeout: STRIPE_TIMEOUT_MS,
    maxNetworkRetries: 1,
  };
  if (process.env.STRIPE_API_HOST) {
    options.host = process.env.STRIPE_API_HOST;
    options.port = Number(process.env.STRIPE_API_PORT || 12111);
    options.protocol = "http";
  }
  return new Stripe(key, options);
}

export const LIFETIME_UNTIL = "9999-12-31";
const LIFETIME_UNIX = Math.floor(Date.UTC(9999, 11, 31) / 1000);

// Finding 6: a token names the install it unlocks, so it is unique per
// install, useless anywhere else, and traceable to its row.
//   payload: ramp:<install_id>:<YYYY-MM-DD>   (lower-case install id)
export function signRamp(installId, day) {
  if (!idPattern.test(installId || "")) {
    throw new Error("bad install id");
  }
  if (!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(day || "")) {
    throw new Error("bad ramp date");
  }
  return signPayload(`ramp:${installId.toLowerCase()}:${day}`);
}

function inlineSigningKeyPem() {
  const explicit = process.env.WARMTH_LICENSE_KEY_PEM;
  if (explicit !== undefined && explicit !== "") {
    return explicit.replace(/(?:\\r)?\\n/g, "\n").trim();
  }
  const fallback = process.env.WARMTH_LICENSE_KEY;
  if (typeof fallback === "string" && fallback.trimStart().startsWith("-----BEGIN")) {
    return fallback.replace(/(?:\\r)?\\n/g, "\n").trim();
  }
  return null;
}

let cachedSigningKey = null;
function loadSigningKey() {
  const inlinePem = inlineSigningKeyPem();
  if (inlinePem !== null) {
    if (cachedSigningKey && cachedSigningKey.inlinePem === inlinePem) {
      return cachedSigningKey.key;
    }
    const key = createPrivateKey(inlinePem);
    if (key.asymmetricKeyType !== "ed25519") {
      throw new Error("license key is not Ed25519");
    }
    cachedSigningKey = { inlinePem, key };
    return key;
  }
  const path = licenseKeyPath();
  const st = statSync(path);
  if (
    cachedSigningKey &&
    cachedSigningKey.path === path &&
    cachedSigningKey.mtimeMs === st.mtimeMs &&
    cachedSigningKey.size === st.size
  ) {
    return cachedSigningKey.key;
  }
  const key = createPrivateKey(readFileSync(path));
  if (key.asymmetricKeyType !== "ed25519") {
    throw new Error("license key is not Ed25519");
  }
  cachedSigningKey = { path, mtimeMs: st.mtimeMs, size: st.size, key };
  return key;
}

function signPayload(text) {
  const payload = Buffer.from(text);
  const signature = sign(null, payload, loadSigningKey());
  return `${payload.toString("base64")}.${signature.toString("base64")}`;
}

// The server's clock, for the app's expiry check, so setting a Mac's clock
// back can't keep an expired license alive. Bound to the install so it
// can't be replayed on another Mac.
//   payload: warmth-time:<install_id>:<unix seconds>   (lower-case id)
export function signTime(installId, seconds = Math.floor(Date.now() / 1000)) {
  if (!idPattern.test(installId || "")) {
    throw new Error("bad install id");
  }
  if (!Number.isSafeInteger(seconds) || seconds < 0) {
    throw new Error("bad time");
  }
  return signPayload(`warmth-time:${installId.toLowerCase()}:${seconds}`);
}

// A sanity bound on the server's own clock. A Mac keeps the newest signed
// time it has seen, so one signed far ahead would expire its license for
// good; a time before this code existed means the clock is unset. Outside
// the bound no time is sent, and the app falls back to its own clock. Move
// both dates forward together, in a release, before the ceiling.
export const timeFloor = Date.UTC(2026, 0, 1) / 1000; // 2026-01-01
export const timeCeiling = Date.UTC(2036, 9, 1) / 1000; // floor + 10 years
const systemClock = () => Math.floor(Date.now() / 1000);
let clock = systemClock;
export function useClockForTests(next) {
  clock = next || systemClock;
}

// The signed time for a /license reply, or null: out of bounds, or the
// key can't be read. Never an error, so a lapsed reply still goes out.
export function serverTimeToken(installId) {
  const now = clock();
  if (!Number.isSafeInteger(now) || now < timeFloor || now > timeCeiling) {
    return null;
  }
  try {
    return signTime(installId, now);
  } catch {
    return null;
  }
}

// The payload a token carries, or null.
export function tokenPayload(token) {
  if (typeof token !== "string") {
    return null;
  }
  const dot = token.indexOf(".");
  if (dot <= 0) {
    return null;
  }
  return Buffer.from(token.slice(0, dot), "base64").toString("utf8");
}

function tokenBoundTo(token, installId, until) {
  return tokenPayload(token) === `ramp:${installId.toLowerCase()}:${until}`;
}

export function secretHash(secret) {
  if (typeof secret !== "string" || !/^[0-9a-f]{64}$/.test(secret)) {
    return null;
  }
  return createHash("sha256").update(secret).digest("hex");
}

function sameHash(a, b) {
  if (typeof a !== "string" || typeof b !== "string" || a.length !== b.length) {
    return false;
  }
  return timingSafeEqual(Buffer.from(a), Buffer.from(b));
}

export function utcDate(unix) {
  const date = new Date(unix * 1000);
  const month = String(date.getUTCMonth() + 1).padStart(2, "0");
  const day = String(date.getUTCDate()).padStart(2, "0");
  return `${date.getUTCFullYear()}-${month}-${day}`;
}

class StoreError extends Error {}

const storeCache = new Map();
const MAX_ARCHIVED = 500;
const MAX_HELD = 500;

function readStore({ clone = true } = {}) {
  const path = storeFile();
  let st;
  try {
    st = statSync(path);
  } catch (error) {
    if (error.code === "ENOENT") {
      storeCache.delete(path);
      return { installs: {} };
    }
    throw error;
  }
  const cached = storeCache.get(path);
  if (
    cached &&
    cached.ino === st.ino &&
    cached.mtimeMs === st.mtimeMs &&
    cached.size === st.size
  ) {
    return clone ? structuredClone(cached.store) : cached.store;
  }
  let text;
  try {
    text = readFileSync(path, "utf8");
  } catch (error) {
    if (error.code === "ENOENT") {
      storeCache.delete(path);
      return { installs: {} };
    }
    throw error;
  }
  let store;
  try {
    store = JSON.parse(text);
  } catch {
    throw new StoreError("license store is unreadable");
  }
  if (
    store == null ||
    typeof store !== "object" ||
    Array.isArray(store) ||
    store.installs == null ||
    typeof store.installs !== "object" ||
    Array.isArray(store.installs) ||
    (store.events != null && (typeof store.events !== "object" || Array.isArray(store.events))) ||
    (store.subscriptions != null &&
      (typeof store.subscriptions !== "object" || Array.isArray(store.subscriptions))) ||
    (store.archived != null && !Array.isArray(store.archived))
  ) {
    throw new StoreError("license store is unreadable");
  }
  storeCache.set(path, {
    ino: st.ino,
    mtimeMs: st.mtimeMs,
    size: st.size,
    store,
  });
  return clone ? structuredClone(store) : store;
}

function readStoreReadonly() {
  return readStore({ clone: false });
}

function writeStore(store) {
  const path = storeFile();
  mkdirSync(dirname(path), { recursive: true });
  const tmp = `${path}.${process.pid}.${randomBytes(4).toString("hex")}.tmp`;
  const data = `${JSON.stringify(store)}\n`;
  let fd = -1;
  try {
    fd = openSync(tmp, "wx", 0o600);
    writeSync(fd, data, null, "utf8");
    fsyncSync(fd);
    closeSync(fd);
    fd = -1;
    renameSync(tmp, path);
    try {
      const st = statSync(path);
      storeCache.set(path, {
        ino: st.ino,
        mtimeMs: st.mtimeMs,
        size: st.size,
        store: structuredClone(store),
      });
    } catch {
      storeCache.delete(path);
    }
  } catch (error) {
    if (fd >= 0) {
      try {
        closeSync(fd);
      } catch {}
    }
    rmSync(tmp, { force: true });
    throw error;
  }
}

const LOCK_STALE_MS = 30_000;
const LOCK_TIMEOUT_MS = 5_000;
const LOCK_POLL_MS = 20;
const DEFAULT_MAX_BODY_BYTES = 65_536;
const WEBHOOK_MAX_BODY_BYTES = 1024 * 1024;
const DEFAULT_RATE_LIMIT_MAX = 30;
const DEFAULT_LICENSE_RATE_LIMIT_MAX = 120;
const DEFAULT_WEBHOOK_RATE_LIMIT_MAX = 240;
const DEFAULT_RATE_LIMIT_WINDOW_MS = 60_000;
const DEFAULT_RATE_LIMIT_BUCKETS = 10_000;

function tryBreakStaleLock(lock) {
  let st;
  try {
    st = statSync(lock);
  } catch {
    return false;
  }
  if (Date.now() - st.mtimeMs <= LOCK_STALE_MS) {
    return false;
  }
  let again;
  try {
    again = statSync(lock);
  } catch {
    return false;
  }
  if (again.ino === st.ino && again.mtimeMs === st.mtimeMs) {
    const retired = `${lock}.stale-${process.pid}-${Date.now()}-${randomBytes(4).toString("hex")}`;
    try {
      renameSync(lock, retired);
    } catch (error) {
      if (error.code === "ENOENT") {
        return false;
      }
      throw error;
    }
    rmSync(retired, { recursive: true, force: true });
    return true;
  }
  return false;
}

function releaseLock(lock, owner, lockIno) {
  try {
    if (lockIno !== undefined && statSync(lock).ino !== lockIno) {
      return;
    }
    if (readFileSync(join(lock, "owner"), "utf8") !== owner) {
      return;
    }
  } catch {
    return;
  }
  try {
    unlinkSync(join(lock, "owner"));
  } catch (error) {
    if (error.code !== "ENOENT") {
      return;
    }
  }
  try {
    rmdirSync(lock);
  } catch (error) {
    if (error.code !== "ENOENT" && error.code !== "ENOTEMPTY") {
      throw error;
    }
  }
}

function runWithLock(lock, change) {
  const owner = `${process.pid}-${Date.now()}-${randomBytes(8).toString("hex")}`;
  let lockIno;
  let wroteOwner = false;
  try {
    lockIno = statSync(lock).ino;
    writeFileSync(join(lock, "owner"), owner);
    wroteOwner = true;
    const store = readStore();
    const saved = change(store);
    writeStore(store);
    return saved;
  } finally {
    if (wroteOwner) {
      releaseLock(lock, owner, lockIno);
    } else if (lockIno !== undefined) {
      try {
        if (statSync(lock).ino === lockIno) {
          unlinkSync(join(lock, "owner"));
          rmdirSync(lock);
        }
      } catch {
        try {
          if (statSync(lock).ino === lockIno) {
            rmdirSync(lock);
          }
        } catch {}
      }
    }
  }
}

function withStore(change) {
  const lock = `${storeFile()}.lock`;
  mkdirSync(dirname(lock), { recursive: true });
  const started = Date.now();
  for (;;) {
    try {
      mkdirSync(lock);
      break;
    } catch (error) {
      if (error.code !== "EEXIST") {
        throw error;
      }
      if (tryBreakStaleLock(lock)) {
        continue;
      }
      if (Date.now() - started > LOCK_TIMEOUT_MS) {
        throw new StoreError("license store is locked");
      }
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, LOCK_POLL_MS);
    }
  }
  return runWithLock(lock, change);
}

const storeQueues = new Map();
let localWebhookStripe = null;

async function withStoreAsync(change) {
  const path = storeFile();
  const prev = storeQueues.get(path) || Promise.resolve();
  let releaseQueue;
  const current = new Promise((resolve) => {
    releaseQueue = resolve;
  });
  const tail = prev.then(() => current, () => current);
  storeQueues.set(path, tail);
  await prev;
  try {
    const lock = `${path}.lock`;
    mkdirSync(dirname(lock), { recursive: true });
    const started = Date.now();
    for (;;) {
      try {
        mkdirSync(lock);
        break;
      } catch (error) {
        if (error.code !== "EEXIST") {
          throw error;
        }
        if (tryBreakStaleLock(lock)) {
          continue;
        }
        if (Date.now() - started > LOCK_TIMEOUT_MS) {
          throw new StoreError("license store is locked");
        }
        await new Promise((resolve) => setTimeout(resolve, LOCK_POLL_MS));
      }
    }
    return runWithLock(lock, change);
  } finally {
    releaseQueue();
    if (storeQueues.get(path) === tail) {
      storeQueues.delete(path);
    }
  }
}

export function saveLicense(installId, fields) {
  const id = typeof installId === "string" ? installId.toLowerCase() : installId;
  return withStore((store) => {
    store.installs[id] = {
      ...(store.installs[id] || {}),
      ...fields,
    };
    return store.installs[id];
  });
}

function utcToday() {
  return new Date(clock() * 1000).toISOString().slice(0, 10);
}

// The install's current license, or null. Only a token bound to this
// install and the row's day counts (finding 6, N2): rows holding an old
// unbound "ramp:<day>" token were test rows and are not served.
export function licenseFor(installId) {
  if (typeof installId !== "string" || !idPattern.test(installId)) {
    return null;
  }
  const id = installId.toLowerCase();
  const row = readStoreReadonly().installs[id];
  return liveLicense(row, id) ? structuredClone(row) : null;
}

// Whether a row holds a license that is in force today: active, not
// revoked, unexpired, with a token bound to this install.
function liveLicense(row, installId) {
  if (!row || !row.active || row.revoked || typeof row.until !== "string") {
    return false;
  }
  return row.until >= utcToday() && tokenBoundTo(row.token, installId, row.until);
}

// Whether an install's row is someone's: its license is active (even past
// its day) or one of its subscriptions hasn't been cancelled. Such a row is
// never archived or changed for a purchase with another secret (v5, H1:
// anyone who knows an install id could otherwise pay once to lock its Mac
// out), and its install id can't be bought from another Mac.
function liveSubscriptions(row) {
  const canceled = Array.isArray(row.canceled) ? row.canceled : [];
  const periods = periodsOf(row);
  const today = utcToday();
  return [...new Set([...Object.keys(periods), row.subscription])].filter((subscription) => {
    if (!(subscription || (subscription === "" && Object.hasOwn(periods, "")))) {
      return false;
    }
    if (canceled.includes(subscription)) {
      return false;
    }
    const until = periods[subscription];
    if (typeof until === "string" && until < today) {
      return false;
    }
    return true;
  });
}
function rowInUse(row, installId) {
  return Boolean(
    row && (row.active === true || liveLicense(row, installId) || liveSubscriptions(row).length > 0),
  );
}
// v6 M1: whether a row belongs to someone against another secret. Any row
// holding a Mac's secret does, lapsed or not, so a lapsed customer's
// install id can't be bought out from under them (they buy again with their
// own secret; one who lost it gets a new one from support: reset-secret).
// A row with no secret (none are made any more) is claimed only while in
// use.
function rowClaimed(row, installId) {
  return Boolean(row && (row.secret_hash || rowInUse(row, installId)));
}

// v5: purchases set aside because they were paid with another secret for
// an install in use (from a checkout opened before that install's row
// existed or while it was unused). Each is the buyer's own new
// subscription; it is cancelled and its payment refunded (settleHeld).
// Nothing else is touched.
function heldList(store) {
  if (!Array.isArray(store.held)) {
    store.held = [];
  }
  return store.held;
}
function heldEntry(subscription) {
  const held = readStoreReadonly().held;
  if (!Array.isArray(held)) {
    return null;
  }
  const entry = held.find((item) => item.subscription === subscription);
  return entry ? { ...entry } : null;
}

// v5, L2: alerts support must act on, appended to alerts.jsonl next to the
// store (server/data/alerts.jsonl) and, when SUPPORT_ALERT_WEBHOOK_URL is
// set, POSTed there as JSON. One alert per kind and key (a checkout session,
// or an install and subscription). Alerts carry ids only, never a secret or
// a secret's hash.
export function alertsFile() {
  return process.env.WARMTH_ALERTS_FILE || join(dirname(storeFile()), "alerts.jsonl");
}
export function listAlerts() {
  let text = "";
  try {
    text = readFileSync(alertsFile(), "utf8");
  } catch (error) {
    if (error.code === "ENOENT") {
      return [];
    }
    throw error;
  }
  const alerts = [];
  for (const line of text.split("\n")) {
    try {
      if (line.trim()) {
        alerts.push(JSON.parse(line));
      }
    } catch {
      // A torn last line from a crash is skipped.
    }
  }
  return alerts;
}
const deliveries = new Set();
const alertDedupeCache = new Map();
function knownAlertDedupes(file) {
  let st;
  try {
    st = statSync(file);
  } catch {
    alertDedupeCache.delete(file);
    return new Set();
  }
  const cached = alertDedupeCache.get(file);
  if (
    cached &&
    cached.ino === st.ino &&
    cached.mtimeMs === st.mtimeMs &&
    cached.size === st.size
  ) {
    return cached.set;
  }
  const set = new Set(listAlerts().map((alert) => alert.dedupe).filter(Boolean));
  alertDedupeCache.set(file, { ino: st.ino, mtimeMs: st.mtimeMs, size: st.size, set });
  return set;
}
function raiseAlert(kind, key, message, details = {}) {
  const dedupe = `${kind}:${key}`;
  // The line is also logged, so it stays greppable in the server log.
  console.error(message);
  try {
    const file = alertsFile();
    const seen = knownAlertDedupes(file);
    if (seen.has(dedupe)) {
      return false;
    }
    const alert = { at: new Date().toISOString(), kind, dedupe, message, ...details };
    mkdirSync(dirname(file), { recursive: true });
    appendFileSync(file, `${JSON.stringify(alert)}\n`, { mode: 0o600 });
    seen.add(dedupe);
    const hook = process.env.SUPPORT_ALERT_WEBHOOK_URL;
    if (hook) {
      const delivery = fetch(hook, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(alert),
        signal: AbortSignal.timeout(5000),
      })
        .then((response) => {
          if (!response.ok) {
            console.error(`support alert webhook: HTTP ${response.status}`);
          }
        })
        .catch((error) => console.error(`support alert webhook: ${error?.message}`))
        .finally(() => deliveries.delete(delivery));
      deliveries.add(delivery);
    }
    return true;
  } catch (error) {
    console.error(`could not record the alert: ${error?.message}`);
    return false;
  }
}
// For tests and shutdown: waits for webhook deliveries in flight.
export async function flushAlerts() {
  await Promise.all([...deliveries]);
}

// R1 (patch review v2): which install each Stripe subscription pays for,
// recorded when the subscription first attaches to a row. Payments and
// cancellations follow this, never an install id that may have changed
// hands since. null marks a subscription whose row was archived: its
// events are ignored.
function subscriptionIndex(store) {
  if (store.subscriptions == null) {
    store.subscriptions = {};
  }
  return store.subscriptions;
}

// Moves a row out of the way (kept under archived for support) and stops
// routing its payment keys anywhere.
function archiveRow(store, installId, reason) {
  const row = store.installs[installId];
  if (!row) {
    return;
  }
  store.archived = Array.isArray(store.archived) ? store.archived : [];
  store.archived.push({
    install: installId,
    at: Math.floor(Date.now() / 1000),
    reason,
    row,
  });
  if (store.archived.length > MAX_ARCHIVED) {
    store.archived.splice(0, store.archived.length - MAX_ARCHIVED);
  }
  const index = subscriptionIndex(store);
  for (const subscription of [...Object.keys(row.periods || {}), row.subscription]) {
    if (subscription && (index[subscription] === installId || index[subscription] === undefined)) {
      index[subscription] = null;
    }
  }
  delete store.installs[installId];
}

// N3, R1: moves a license to another install id, for a Mac that lost its
// install-id file. Admin only (node admin.js rebind), after confirming the
// customer by their Stripe email: there is no HTTP route, since install ids
// aren't secret. The old id is left with no row at all, and the license's
// subscriptions now route to the new id. A destination that has a license,
// or a row holding some Mac's secret, is refused unless force is set; then
// its row is archived. Returns the moved row, or a string naming why not.
export function rebindLicense(fromId, toId, { force = false } = {}) {
  if (!idPattern.test(fromId || "") || !idPattern.test(toId || "")) {
    return "install_id";
  }
  fromId = fromId.toLowerCase();
  toId = toId.toLowerCase();
  if (fromId === toId) {
    return "same install";
  }
  return withStore((store) => {
    const old = store.installs[fromId];
    if (
      !old ||
      old.revoked ||
      typeof old.until !== "string" ||
      !tokenBoundTo(old.token, fromId, old.until)
    ) {
      return "no license";
    }
    const target = store.installs[toId];
    if (target && (target.active || target.secret_hash || target.revoked) && !force) {
      return "destination has a license or a secret";
    }
    const prevCustomer = target?.seat || target?.customer || null;
    archiveRow(store, toId, "replaced by an admin rebind");
    if (prevCustomer) {
      refreshSeats(store, prevCustomer);
    }
    const moved = { ...old, rebound_from: fromId, token: signRamp(toId, old.until) };
    store.installs[toId] = moved;
    delete store.installs[fromId];
    const index = subscriptionIndex(store);
    for (const subscription of [...Object.keys(moved.periods || {}), moved.subscription]) {
      if (subscription && (index[subscription] === fromId || index[subscription] === undefined)) {
        index[subscription] = toId;
      }
    }
    return moved;
  });
}

// A new random install secret: 64 hex characters, as the client makes.
function newSecret() {
  return randomBytes(32).toString("hex");
}

// R2: for a Mac that lost only its install-secret file. The row gets a new
// secret; only its hash is stored. The secret itself is returned once (in
// the result's secret field, never stored or logged) for support to pass to
// the customer, who enters it with "warmth license secret --replace".
// Renewals of the row's subscriptions keep the new secret.
export function resetSecret(installId) {
  if (!idPattern.test(installId || "")) {
    return null;
  }
  return withStore((store) => {
    const row = store.installs[installId.toLowerCase()];
    if (!row) {
      return null;
    }
    const secret = newSecret();
    row.secret_hash = secretHash(secret);
    row.secret_source = "reset-secret";
    row.secret_at = new Date().toISOString();
    return { ...row, secret };
  });
}

export function revokeLicense(installId) {
  if (!idPattern.test(installId || "")) {
    return null;
  }
  const id = installId.toLowerCase();
  return withStore((store) => {
    const row = store.installs[id];
    if (!row) {
      return null;
    }
    row.revoked = true;
    row.active = false;
    refreshSeats(store, row.seat || row.customer);
    return row;
  });
}

export function unrevokeLicense(installId) {
  if (!idPattern.test(installId || "")) {
    return null;
  }
  const id = installId.toLowerCase();
  return withStore((store) => {
    const row = store.installs[id];
    if (!row) {
      return null;
    }
    row.revoked = false;
    if (!row.seat) {
      row.periods = periodsOf(row);
      settleRow(row, id);
    }
    refreshSeats(store, row.seat || row.customer);
    return row;
  });
}

// One Stripe customer covers up to 3 Macs. The subscription index still
// names the Mac that paid, so renewals, cancellations, and held purchases
// stay on that path. Each other Mac is a seat row: its own secret, and a
// token signed for its own install id, riding the paying row's day.
const seatCap = 3;
const seatCodeMs = 15 * 60 * 1000;
const webClaimWindowSeconds = 24 * 60 * 60;

function webClaims(store) {
  if (!store.web_claims || typeof store.web_claims !== "object" || Array.isArray(store.web_claims)) {
    store.web_claims = {};
  }
  return store.web_claims;
}

function pruneWebClaims(store) {
  const claims = webClaims(store);
  const cutoff = Math.floor(Date.now() / 1000) - kEventDays * 86400;
  for (const [key, entry] of Object.entries(claims)) {
    if (
      !entry ||
      typeof entry !== "object" ||
      (entry.claimed_by && typeof entry.claimed_at === "number" && entry.claimed_at < cutoff)
    ) {
      delete claims[key];
    }
  }
  return claims;
}

function rememberWebPaidInStore(store, session) {
  if (!session || session.payment_status !== "paid" || session.metadata?.source !== "web") {
    return null;
  }
  const sessionId = idOf(session.id);
  if (!sessionId) {
    return null;
  }
  const claims = pruneWebClaims(store);
  const paymentIntent = idOf(session.payment_intent);
  const customer = idOf(session.customer);
  const refunded = Boolean(
    paymentIntent && Object.hasOwn(store.refunded_intents || {}, paymentIntent),
  );
  const existing = claims[sessionId];
  if (existing) {
    if (paymentIntent && !existing.payment_intent) {
      existing.payment_intent = paymentIntent;
    }
    if (customer && !existing.customer) {
      existing.customer = customer;
    }
    if (refunded) {
      existing.revoked = true;
      existing.code_hash = null;
    }
    return existing;
  }
  const entry = {
    session: sessionId,
    payment_intent: paymentIntent || null,
    customer: customer || null,
    code_hash: null,
    created_at: Math.floor(Date.now() / 1000),
    claimed_by: null,
    claimed_at: null,
    revoked: refunded,
  };
  claims[sessionId] = entry;
  return entry;
}

async function rememberWebPaid(session) {
  return withStoreAsync((store) => rememberWebPaidInStore(store, session));
}

async function issueWebClaimCodeAsync(session) {
  await onSessionCompleted(session, null, null);
  const sessionId = idOf(session.id);
  if (!sessionId) {
    return { status: "pending" };
  }
  return withStoreAsync((store) => {
    const claim = webClaims(store)[sessionId];
    if (!claim) {
      return { status: "pending" };
    }
    if (claim.revoked) {
      return { status: "revoked" };
    }
    if (claim.claimed_by) {
      return { status: "claimed" };
    }
    const now = Math.floor(Date.now() / 1000);
    if (typeof claim.created_at !== "number" || now - claim.created_at > webClaimWindowSeconds) {
      return { status: "expired" };
    }
    const code = randomBytes(5).toString("hex");
    claim.code_hash = codeHash(code);
    return { status: "ok", code };
  });
}

function seatCodeList(store) {
  if (!Array.isArray(store.seat_codes)) {
    store.seat_codes = [];
  }
  return store.seat_codes;
}

function codeHash(code) {
  if (typeof code !== "string") {
    return null;
  }
  const trimmed = code.replace(/\s+/g, "").toLowerCase();
  if (!/^[0-9a-f]{10}$/.test(trimmed)) {
    return null;
  }
  return createHash("sha256").update(trimmed).digest("hex");
}

function pruneSeatCodes(store) {
  const now = Date.now();
  const list = seatCodeList(store);
  store.seat_codes = list.filter((entry) => entry && typeof entry.exp === "number" && entry.exp > now);
  return store.seat_codes;
}

// The paying Mac for this customer: a live row that is not itself a seat.
function bestPayer(store, customer) {
  let found = null;
  for (const [id, row] of Object.entries(store.installs || {})) {
    if (!row || row.seat || row.customer !== customer || !liveLicense(row, id)) {
      continue;
    }
    if (!found || row.until > found.row.until) {
      found = { id, row };
    }
  }
  return found;
}

function liveCustomerInstalls(store, customer) {
  const ids = [];
  for (const [id, row] of Object.entries(store.installs || {})) {
    if (!row || row.revoked || !liveLicense(row, id)) {
      continue;
    }
    if (row.seat === customer || (!row.seat && row.customer === customer)) {
      ids.push(id);
    }
  }
  return ids;
}

// Copies the paying Mac's day onto every seat of that customer. A customer
// with no live paying Mac loses the seats' active flag. Saved tokens on
// those Macs still run to the day they already have, same as the payer.
function refreshSeats(store, customer) {
  if (typeof customer !== "string" || customer === "") {
    return;
  }
  const payer = bestPayer(store, customer);
  for (const [id, row] of Object.entries(store.installs || {})) {
    if (!row || row.revoked || row.seat !== customer) {
      continue;
    }
    if (!payer) {
      row.active = false;
      continue;
    }
    row.until = payer.row.until;
    row.customer = customer;
    if (!tokenBoundTo(row.token, id, payer.row.until)) {
      row.token = signRamp(id, payer.row.until);
    }
    row.active = true;
  }
}

function mintSeatCodeInStore(store, installId, presentedHash) {
  const id = installId.toLowerCase();
  const row = store.installs[id];
  if (!row || !sameHash(presentedHash, row.secret_hash)) {
    return { error: "secret" };
  }
  if (!liveLicense(row, id)) {
    return { error: "unlicensed" };
  }
  const customer = row.seat || row.customer;
  if (!customer) {
    return { error: "grant" };
  }
  if (!bestPayer(store, customer)) {
    return { error: "unlicensed" };
  }
  pruneSeatCodes(store);
  const seats = liveCustomerInstalls(store, customer);
  if (seats.length >= seatCap) {
    return { error: "full", seats: seats.length, cap: seatCap };
  }
  const code = randomBytes(5).toString("hex");
  const codes = seatCodeList(store);
  for (let i = codes.length - 1; i >= 0; i -= 1) {
    if (codes[i].customer === customer) {
      codes.splice(i, 1);
    }
  }
  codes.push({
    hash: createHash("sha256").update(code).digest("hex"),
    customer,
    exp: Date.now() + seatCodeMs,
  });
  return { code, seats: seats.length, cap: seatCap };
}

async function mintSeatCodeAsync(installId, presentedHash) {
  if (!idPattern.test(installId || "") || !presentedHash) {
    return { error: "install_id" };
  }
  const id = installId.toLowerCase();
  const snap = readStoreReadonly();
  const row = snap.installs[id];
  if (!row || !sameHash(presentedHash, row.secret_hash)) {
    return { error: "secret" };
  }
  if (!liveLicense(row, id)) {
    return { error: "unlicensed" };
  }
  const customer = row.seat || row.customer;
  if (!customer) {
    return { error: "grant" };
  }
  if (!bestPayer(snap, customer)) {
    return { error: "unlicensed" };
  }
  return withStoreAsync((store) => mintSeatCodeInStore(store, installId, presentedHash));
}

function redeemWebClaimInStore(store, installId, presentedHash, hash) {
  const id = installId.toLowerCase();
  const claims = webClaims(store);
  const claim = Object.values(claims).find(
    (entry) =>
      entry &&
      !entry.revoked &&
      !entry.claimed_by &&
      typeof entry.code_hash === "string" &&
      sameHash(entry.code_hash, hash),
  );
  if (!claim) {
    return { error: "code" };
  }
  const row = store.installs[id];
  if (row && row.revoked) {
    return { error: "claimed" };
  }
  if (row && row.secret_hash && !sameHash(presentedHash, row.secret_hash)) {
    return { error: "claimed" };
  }
  if (row && (liveLicense(row, id) || liveSubscriptions(row).length > 0)) {
    return { error: "licensed" };
  }
  const payKey = claim.payment_intent || claim.session;
  const payer = row || {};
  if (!payer.secret_hash) {
    payer.secret_hash = presentedHash;
    payer.secret_source = "web";
    payer.secret_at = new Date().toISOString();
  }
  delete payer.seat;
  if (claim.customer) {
    payer.customer = claim.customer;
  }
  payer.subscription = payKey;
  const periods = periodsOf(payer);
  periods[payKey] = LIFETIME_UNTIL;
  payer.periods = periods;
  payer.until = LIFETIME_UNTIL;
  payer.token = signRamp(id, LIFETIME_UNTIL);
  payer.active = true;
  payer.revoked = false;
  store.installs[id] = payer;
  subscriptionIndex(store)[payKey] = id;
  claim.claimed_by = id;
  claim.claimed_at = Math.floor(Date.now() / 1000);
  claim.code_hash = null;
  return { token: payer.token, until: payer.until };
}

function redeemSeatInStore(store, installId, presentedHash, hash) {
  const id = installId.toLowerCase();
  pruneSeatCodes(store);
  const list = seatCodeList(store);
  const index = list.findIndex((entry) => sameHash(entry.hash, hash));
  if (index < 0) {
    return redeemWebClaimInStore(store, installId, presentedHash, hash);
  }
  const entry = list[index];
  const payer = bestPayer(store, entry.customer);
  if (!payer) {
    return { error: "unlicensed" };
  }
  const row = store.installs[id];
  if (row && row.revoked) {
    return { error: "claimed" };
  }
  if (row && row.secret_hash && !sameHash(presentedHash, row.secret_hash)) {
    return { error: "claimed" };
  }
  if (row && liveLicense(row, id)) {
    const onCustomer = row.seat === entry.customer || (!row.seat && row.customer === entry.customer);
    if (!onCustomer) {
      return { error: "licensed" };
    }
    list.splice(index, 1);
    return { token: row.token, until: row.until };
  }
  // A row that still has a live subscription is a paying Mac. Joining
  // would take it off the subscription index's path.
  if (row && liveSubscriptions(row).length > 0) {
    return { error: "licensed" };
  }
  const seats = liveCustomerInstalls(store, entry.customer);
  if (!seats.includes(id) && seats.length >= seatCap) {
    return { error: "full", cap: seatCap };
  }
  list.splice(index, 1);
  const seat = row || {};
  if (!seat.secret_hash) {
    seat.secret_hash = presentedHash;
    seat.secret_source = "seat";
    seat.secret_at = new Date().toISOString();
  }
  seat.customer = entry.customer;
  seat.seat = entry.customer;
  delete seat.periods;
  delete seat.subscription;
  delete seat.canceled;
  seat.until = payer.row.until;
  seat.token = signRamp(id, payer.row.until);
  seat.active = true;
  seat.revoked = false;
  store.installs[id] = seat;
  return { token: seat.token, until: seat.until };
}

async function redeemSeatAsync(installId, presentedHash, code) {
  if (!idPattern.test(installId || "") || !presentedHash) {
    return { error: "install_id" };
  }
  const hash = codeHash(code);
  if (!hash) {
    return { error: "code" };
  }
  const snap = readStoreReadonly();
  const now = Date.now();
  const list = Array.isArray(snap.seat_codes) ? snap.seat_codes : [];
  const hasSeatCode = list.some(
    (entry) => entry && typeof entry.exp === "number" && entry.exp > now && sameHash(entry.hash, hash),
  );
  const claims =
    snap.web_claims && typeof snap.web_claims === "object" && !Array.isArray(snap.web_claims)
      ? Object.values(snap.web_claims)
      : [];
  const hasWebClaim = claims.some(
    (entry) =>
      entry &&
      !entry.revoked &&
      !entry.claimed_by &&
      typeof entry.code_hash === "string" &&
      sameHash(entry.code_hash, hash),
  );
  if (!hasSeatCode && !hasWebClaim) {
    return { error: "code" };
  }
  return withStoreAsync((store) => redeemSeatInStore(store, installId, presentedHash, hash));
}

// Finding 7: Stripe retries and reorders events. Each event id is handled
// once; ids are kept for kEventDays, longer than Stripe's 3-day retry window.
const kEventDays = 30;

export function eventSeen(eventId) {
  return Boolean(readStoreReadonly().events?.[eventId]);
}

function noteEventInStore(store, eventId) {
  const now = Math.floor(Date.now() / 1000);
  const events = store.events || {};
  for (const [id, at] of Object.entries(events)) {
    if (typeof at !== "number" || now - at > kEventDays * 86400) {
      delete events[id];
    }
  }
  events[eventId] = now;
  store.events = events;
  return true;
}

async function noteEventAsync(eventId) {
  return withStoreAsync((store) => noteEventInStore(store, eventId));
}

// Each subscription's paid-through day, keyed by subscription id ("" for a
// payment without one). Rows written before this kept a single
// subscription and until; those seed the map.
function periodsOf(row) {
  if (row.periods && typeof row.periods === "object" && !Array.isArray(row.periods)) {
    return row.periods;
  }
  const periods = {};
  if (typeof row.until === "string" && !row.seat) {
    periods[typeof row.subscription === "string" ? row.subscription : ""] = row.until;
  }
  return periods;
}

// Points the row at its live subscription that runs longest: until, the
// subscription, active and a token bound to that day. A row with no live
// subscription is switched off and keeps its last day and token.
function settleRow(row, installId) {
  const canceled = Array.isArray(row.canceled) ? row.canceled : [];
  let best = null;
  for (const [subscription, until] of Object.entries(row.periods || {})) {
    if (typeof until !== "string" || (subscription && canceled.includes(subscription))) {
      continue;
    }
    if (best == null || until > best[1]) {
      best = [subscription, until];
    }
  }
  if (best == null) {
    row.active = false;
    return row;
  }
  row.until = best[1];
  if (best[0]) {
    row.subscription = best[0];
  }
  if (!tokenBoundTo(row.token, installId, row.until)) {
    row.token = signRamp(installId, row.until);
  }
  row.active = true;
  return row;
}

// Records a paid period (finding 7, N1). Each subscription's day only moves
// forward, a subscription that was deleted (or a revoked install) can't be
// switched back on by a late or replayed payment event, and the license
// follows whichever live subscription runs longest. A customer who cancels a
// yearly plan and then buys a monthly one gets the monthly's day, earlier
// or not, and a late event from the deleted plan can't take it away.
function noteRefundedIntent(store, paymentIntent) {
  if (!paymentIntent) {
    return;
  }
  const now = Math.floor(Date.now() / 1000);
  const refunded = store.refunded_intents || {};
  for (const [id, at] of Object.entries(refunded)) {
    if (typeof at !== "number" || now - at > kEventDays * 86400) {
      delete refunded[id];
    }
  }
  refunded[paymentIntent] = now;
  store.refunded_intents = refunded;
}

export async function rememberPaid(installId, untilUnix, details = {}) {
  if (!idPattern.test(installId || "") || !untilUnix) {
    return null;
  }
  installId = installId.toLowerCase();
  const until = utcDate(untilUnix);
  const { subscription = null, customer = null, secret = null, session = null } = details;
  return withStoreAsync((store) => {
    noteSessionCompletedInStore(store, session);
    if (subscription && Object.hasOwn(store.refunded_intents || {}, subscription)) {
      return null;
    }
    const index = subscriptionIndex(store);
    let row;
    let firstAttach = false;
    if (subscription && Object.hasOwn(index, subscription)) {
      // R1: a subscription pays for the install it first attached to (or
      // was moved to by an admin rebind), whatever its metadata says now.
      if (index[subscription] == null) {
        const existingHeld = heldList(store).find((entry) => entry.subscription === subscription);
        return existingHeld && existingHeld.status !== "refunded" ? { held: subscription } : null;
      }
      installId = index[subscription];
      row = store.installs[installId];
      if (!row) {
        return null;
      }
    } else {
      row = store.installs[installId];
      // Rows from before the index already list their subscriptions.
      const known = Boolean(row && subscription && Object.hasOwn(periodsOf(row), subscription));
      // R1: a new purchase joins the install's row only when the buyer's
      // Mac holds that row's secret. Otherwise the row belongs to someone
      // else (or to a secret this Mac lost) and the buyer gets a fresh one.
      if (!known && !secret) {
        // Every license belongs to a Mac's secret; a purchase without one
        // (no client sends that) unlocks nothing.
        return null;
      }
      if (row && !known && !sameHash(secret, row.secret_hash)) {
        if (rowClaimed(row, installId)) {
          // v5 H1, v6 M1: the row is someone's. It is left exactly as it was; the
          // purchase is held, and settleHeld cancels and refunds it. (A Mac
          // that lost its secret gets a new one from support: reset-secret.)
          if (!subscription) {
            return null;
          }
          index[subscription] = null;
          const held = heldList(store);
          if (!held.some((entry) => entry.subscription === subscription)) {
            held.push({
              subscription,
              install: installId,
              session: session || null,
              // So the buyer's Mac can be told its purchase was refunded
              // (v5 L3). Kept in the store only, never in an alert.
              secret_hash: secret,
              customer,
              at: Math.floor(Date.now() / 1000),
              status: "pending",
            });
            if (held.length > MAX_HELD) {
              held.splice(0, held.length - MAX_HELD);
            }
          }
          return { held: subscription };
        }
        // Nobody's: no secret, no active license and no live subscription.
        archiveRow(store, installId, "replaced by a purchase with another secret");
        row = undefined;
      }
      row = row || {};
      firstAttach = !known;
      const hasOtherLive =
        firstAttach &&
        subscription &&
        liveSubscriptions(row).some(
          (k) =>
            k !== subscription &&
            typeof row.periods?.[k] === "string" &&
            row.periods[k] >= utcToday(),
        );
      if (firstAttach && (row.revoked || hasOtherLive)) {
        const canceled = Array.isArray(row.canceled) ? row.canceled : [];
        if (subscription && !canceled.includes(subscription)) {
          index[subscription] = null;
          const held = heldList(store);
          if (!held.some((entry) => entry.subscription === subscription)) {
            held.push({
              subscription,
              install: installId,
              session: session || null,
              secret_hash: secret,
              customer,
              at: Math.floor(Date.now() / 1000),
              status: "pending",
            });
            if (held.length > MAX_HELD) {
              held.splice(0, held.length - MAX_HELD);
            }
          }
          return { held: subscription };
        }
        return null;
      }
      if (subscription) {
        index[subscription] = installId;
      }
    }
    const canceled = Array.isArray(row.canceled) ? row.canceled : [];
    if (row.revoked || (subscription && canceled.includes(subscription))) {
      return null;
    }
    const periods = periodsOf(row);
    const key = subscription || "";
    const had = periods[key];
    const later = typeof had !== "string" || until > had;
    // Within one subscription, a payment that doesn't extend the period
    // can't switch a cancelled install back on: it is a replay or arrived
    // after the cancellation.
    if (!later && row.active === false) {
      return null;
    }
    if (later) {
      periods[key] = until;
    }
    row.periods = periods;
    settleRow(row, installId);
    if (customer && (later || !row.customer)) {
      row.customer = customer;
    }
    // Only a purchase records a secret; a renewal carries the one from its
    // checkout, which may be a secret the Mac has since lost (R2).
    if (firstAttach && secret && !row.secret_hash) {
      row.secret_hash = secret;
      row.secret_source = "purchase";
      row.secret_at = new Date().toISOString();
    }
    // Buying a subscription of its own takes this Mac off someone else's seats.
    if (firstAttach && subscription) {
      if (row.seat && !customer) {
        delete row.customer;
      }
      delete row.seat;
    }
    store.installs[installId] = row;
    refreshSeats(store, row.customer);
    return row;
  });
}

// A license granted by hand (N2: tokens issued outside Stripe get a row, so
// the client's refresh can hand them a bound token). The grant counts as a
// payment without a subscription; a later day replaces an earlier grant.
// Every grant makes a new secret, returned once in the result's secret field
// (never stored or logged) for support to pass on: a row's secret may be a
// squatter's (v5, M1). keepSecret keeps a row's secret (admin --keep-secret),
// once support knows whose it is; the result names its source and age.
export function grantLicense(installId, day, { keepSecret = false } = {}) {
  if (
    !idPattern.test(installId || "") ||
    !/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(day || "") ||
    utcDate(Date.parse(`${day}T00:00:00Z`) / 1000) !== day
  ) {
    return null;
  }
  installId = installId.toLowerCase();
  return withStore((store) => {
    const row = store.installs[installId] || {};
    if (row.revoked) {
      return null;
    }
    let secret = null;
    const previous = row.secret_hash
      ? { source: row.secret_source || "unknown", at: row.secret_at || null }
      : null;
    if (!row.secret_hash || !keepSecret) {
      secret = newSecret();
      row.secret_hash = secretHash(secret);
      row.secret_source = "grant";
      row.secret_at = new Date().toISOString();
    }
    const periods = periodsOf(row);
    if (typeof periods[""] !== "string" || day > periods[""]) {
      periods[""] = day;
    }
    row.periods = periods;
    if (row.seat) {
      delete row.seat;
      delete row.customer;
    }
    settleRow(row, installId);
    store.installs[installId] = row;
    refreshSeats(store, row.customer);
    return { ...row, ...(secret ? { secret } : {}), previous_secret: previous };
  });
}

function idOf(value) {
  return typeof value === "string" ? value : value?.id || null;
}

async function updateHeldEntry(subscription, fields) {
  return withStoreAsync((store) => {
    const entry = heldList(store).find((held) => held.subscription === subscription);
    if (entry) {
      Object.assign(entry, fields);
    }
    return entry || null;
  });
}

// What a held buyer is told, on /success and by /license (v5 L3). v8:
// "refunded" only once the refund succeeded; until then it is pending.
const refundedMessage = "This purchase was refunded; contact support";
const pendingMessage = "This purchase is being reversed; contact support";
function heldReply(entry) {
  return entry?.status === "refunded"
    ? { error: "refunded", message: refundedMessage }
    : { error: "pending", message: pendingMessage };
}

async function settleHeldPayment(stripe, purchaseKey, { session = null, hooks = null } = {}) {
  const entry = heldEntry(purchaseKey);
  if (!entry || entry.status === "refunded") {
    return null;
  }
  const sessionId = entry.session || idOf(session) || null;
  const key = sessionId || purchaseKey;
  const details = {
    install: entry.install,
    payment_intent: purchaseKey,
    customer: entry.customer || null,
    session: sessionId,
  };
  if (!purchaseKey.startsWith("pi_")) {
    await updateHeldEntry(purchaseKey, {
      status: "failed",
      failed_at: Math.floor(Date.now() / 1000),
    });
    raiseAlert(
      "REFUND-FAILED",
      key,
      `REFUND-FAILED: held session ${sessionId || "(unknown)"} payment ${purchaseKey} ` +
        "has no payment_intent to refund; do it by hand",
      details,
    );
    return null;
  }
  raiseAlert(
    "MISMATCHED-PURCHASE",
    key,
    `MISMATCHED-PURCHASE: install ${entry.install} is in use under another secret; ` +
      `session ${sessionId || "(unknown)"} payment ${purchaseKey} was held, ` +
      "and is being refunded",
    details,
  );
  if (!stripe) {
    await updateHeldEntry(purchaseKey, {
      status: "failed",
      failed_at: Math.floor(Date.now() / 1000),
    });
    raiseAlert(
      "REFUND-FAILED",
      key,
      `REFUND-FAILED: Stripe is not configured to refund held session ${sessionId || "(unknown)"} ` +
        `payment ${purchaseKey}; do it by hand`,
      details,
    );
    throw new Error("Stripe is not configured to refund held payment");
  }
  let refund = null;
  try {
    refund = await stripe.refunds.create(
      { payment_intent: purchaseKey },
      { idempotencyKey: `refund-${key}` },
    );
  } catch (error) {
    if (error?.code !== "charge_already_refunded") {
      await updateHeldEntry(purchaseKey, {
        status: "failed",
        failed_at: Math.floor(Date.now() / 1000),
      });
      raiseAlert(
        "REFUND-FAILED",
        key,
        `REFUND-FAILED: could not refund held session ${sessionId || "(unknown)"} ` +
          `payment ${purchaseKey}; do it by hand`,
        details,
      );
      throw error;
    }
  }
  if (hooks?.afterRefund) {
    hooks.afterRefund();
  }
  await updateHeldEntry(purchaseKey, {
    status: "refunded",
    refund: refund?.id || entry.refund || null,
    settled_at: Math.floor(Date.now() / 1000),
  });
  return null;
}

const inFlightSessions = new Map();

export async function onSessionCompleted(session, stripe, hooks = null) {
  if (session.payment_status !== "paid") {
    return null;
  }
  const installId = session.client_reference_id || session.metadata?.install_id;
  const isWeb = !installId && session.metadata?.source === "web";
  if (!isWeb && !idPattern.test(installId || "")) {
    return null;
  }
  const sessionKey = idOf(session.id);
  const run = async () => {
    if (isWeb) {
      return rememberWebPaid(session);
    }
    const purchaseKey = idOf(session.payment_intent) || idOf(session.id);
    const result = await rememberPaid(installId, LIFETIME_UNIX, {
      subscription: purchaseKey,
      customer: idOf(session.customer),
      secret: session.metadata?.secret_hash || null,
      session: sessionKey,
    });
    if (result?.held) {
      return settleHeldPayment(stripe, result.held, { session, hooks });
    }
    return result;
  };
  if (!sessionKey) {
    return run();
  }
  const existing = inFlightSessions.get(sessionKey);
  if (existing) {
    return existing;
  }
  const promise = run().finally(() => {
    inFlightSessions.delete(sessionKey);
  });
  inFlightSessions.set(sessionKey, promise);
  return promise;
}

export async function onChargeRefunded(charge) {
  const isRefunded =
    charge.refunded === true ||
    (typeof charge.amount === "number" &&
      typeof charge.amount_refunded === "number" &&
      charge.amount > 0 &&
      charge.amount_refunded >= charge.amount);
  if (!isRefunded) {
    return null;
  }
  const paymentIntent = idOf(charge.payment_intent);
  const metaInstall =
    typeof charge.metadata?.install_id === "string" && idPattern.test(charge.metadata.install_id)
      ? charge.metadata.install_id.toLowerCase()
      : null;
  if (!paymentIntent && !metaInstall) {
    return null;
  }
  return withStoreAsync((store) => {
    if (paymentIntent) {
      noteRefundedIntent(store, paymentIntent);
    }
    const index = subscriptionIndex(store);
    let id = null;
    let cancelKey = paymentIntent;
    const piKnown = Boolean(paymentIntent && Object.hasOwn(index, paymentIntent));
    if (paymentIntent) {
      if (piKnown) {
        id = index[paymentIntent];
      } else {
        for (const [candidateId, candidate] of Object.entries(store.installs)) {
          if (
            candidate &&
            (candidate.subscription === paymentIntent ||
              Object.hasOwn(candidate.periods || {}, paymentIntent))
          ) {
            id = candidateId;
            break;
          }
        }
      }
      // If checkout completed without a payment_intent it was keyed by session id (cs_...).
      // Only fall back to metaInstall when the row has a single live cs_ key and no pi_ key,
      // and the payment_intent is not already known (e.g., held or archived),
      // so refunding an unrelated payment_intent cannot revoke a newer active pi_ or cs_ license.
      if (!id && !piKnown && metaInstall && store.installs[metaInstall]) {
        const candidate = store.installs[metaInstall];
        const live = liveSubscriptions(candidate);
        const csKeys = live.filter((key) => key.startsWith("cs_"));
        const piKeys = live.filter((key) => key.startsWith("pi_"));
        if (csKeys.length === 1 && piKeys.length === 0) {
          id = metaInstall;
          cancelKey = csKeys[0];
        }
      }
    } else if (metaInstall && store.installs[metaInstall]) {
      id = metaInstall;
    }
    const row = id ? store.installs[id] : null;
    if (!row) {
      const claims =
        store.web_claims && typeof store.web_claims === "object" && !Array.isArray(store.web_claims)
          ? store.web_claims
          : null;
      if (claims && paymentIntent) {
        for (const claim of Object.values(claims)) {
          if (claim && claim.payment_intent === paymentIntent) {
            claim.revoked = true;
            claim.code_hash = null;
            return claim;
          }
        }
      }
      return null;
    }
    if (cancelKey) {
      const canceled = Array.isArray(row.canceled) ? row.canceled : [];
      if (!canceled.includes(cancelKey)) {
        canceled.push(cancelKey);
      }
      row.canceled = canceled;
      row.periods = periodsOf(row);
      if (liveSubscriptions(row).length === 0) {
        row.revoked = true;
        row.active = false;
      } else {
        settleRow(row, id);
      }
    } else {
      row.revoked = true;
      row.active = false;
    }
    refreshSeats(store, row.seat || row.customer);
    return row;
  });
}

export async function onChargeDisputed(dispute) {
  const paymentIntent = idOf(dispute?.payment_intent);
  const metaInstall =
    typeof dispute?.metadata?.install_id === "string" && idPattern.test(dispute.metadata.install_id)
      ? dispute.metadata.install_id.toLowerCase()
      : null;
  if (!paymentIntent && !metaInstall) {
    return null;
  }
  const key = idOf(dispute?.id) || paymentIntent || metaInstall;
  const result = await onChargeRefunded({
    refunded: true,
    payment_intent: paymentIntent,
    metadata: dispute?.metadata,
  });
  raiseAlert(
    "CHARGE-DISPUTED",
    key,
    `CHARGE-DISPUTED: payment ${paymentIntent || "unknown"} (dispute ${idOf(dispute?.id) || "unknown"}) revoked`,
    { payment_intent: paymentIntent, dispute: idOf(dispute?.id), install: metaInstall },
  );
  return result;
}

export async function drainInFlight() {
  for (let i = 0; i < 8; i++) {
    const pending = [...inFlightSessions.values(), ...storeQueues.values()];
    if (pending.length === 0) {
      return;
    }
    await Promise.allSettled(pending);
  }
}

// v5, L1: /success hands out the token once per checkout session, and only
// within kSuccessSeconds of when this server first saw the session paid.
// After that the app gets it from /license, with its secret.
const kSuccessSeconds = 3600;
function noteSessionCompletedInStore(store, sessionId) {
  if (typeof sessionId !== "string" || !sessionId) {
    return;
  }
  const sessions = (store.sessions ||= {});
  const now = Math.floor(Date.now() / 1000);
  for (const [id, seen] of Object.entries(sessions)) {
    if (now - (seen?.completed_at || 0) > kEventDays * 86400) {
      delete sessions[id];
    }
  }
  sessions[sessionId] ||= { completed_at: now };
}
async function takeSuccessDelivery(sessionId) {
  return withStoreAsync((store) => {
    const sessions = (store.sessions ||= {});
    const now = Math.floor(Date.now() / 1000);
    const seen = (sessions[sessionId] ||= { completed_at: now });
    if (seen.delivered_at || now - seen.completed_at > kSuccessSeconds) {
      return false;
    }
    seen.delivered_at = now;
    return true;
  });
}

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

const inFlightEvents = new Set();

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
