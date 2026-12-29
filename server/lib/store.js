import { randomBytes } from "node:crypto";
import {
  appendFileSync,
  closeSync,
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
import { dirname, join } from "node:path";
import { storeFile } from "./config.js";

export class StoreError extends Error {}

const storeCache = new Map();
export const MAX_ARCHIVED = 500;
export const MAX_HELD = 500;

export function readStore({ clone = true } = {}) {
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

export function readStoreReadonly() {
  return readStore({ clone: false });
}

export function writeStore(store) {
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

export function withStore(change) {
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

export function pendingStoreQueues() {
  return [...storeQueues.values()];
}

export async function withStoreAsync(change) {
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

export function raiseAlert(kind, key, message, details = {}) {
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
