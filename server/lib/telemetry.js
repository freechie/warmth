import { randomBytes } from "node:crypto";
import {
  closeSync,
  fsyncSync,
  mkdirSync,
  openSync,
  readFileSync,
  renameSync,
  rmSync,
  writeSync,
} from "node:fs";
import { dirname, join } from "node:path";
import { storeFile } from "./config.js";
import { utcToday } from "./tokens.js";

const ALLOWED_KEYS = new Set([
  "app_version",
  "os_major",
  "schedule",
  "license_state",
  "cli_installed",
  "night_shift_ok",
]);
const ALLOWED_SCHEDULES = new Set(["off", "custom", "sunset"]);
const ALLOWED_LICENSES = new Set(["trial", "paid", "unlicensed"]);
const APP_VERSION_RE =
  /^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}(?:-[0-9A-Za-z]{1,12}(?:\.[0-9A-Za-z]{1,12})?)?$/;
const OS_MAJOR_RE = /^(?:1[4-9]|[2-9][0-9])$/;
const MAX_VERSION_KEYS_PER_DAY = 64;
const MAX_DAYS_RETAINED = 365;

export function telemetryFile() {
  return process.env.WARMTH_TELEMETRY_FILE || join(dirname(storeFile()), "telemetry.json");
}

export function validateTelemetryPayload(raw) {
  if (raw == null || typeof raw !== "object" || Array.isArray(raw)) {
    return null;
  }
  const keys = Object.keys(raw);
  if (keys.length !== ALLOWED_KEYS.size) {
    return null;
  }
  for (const key of keys) {
    if (!ALLOWED_KEYS.has(key)) {
      return null;
    }
  }
  const {
    app_version: appVersion,
    os_major: osMajor,
    schedule,
    license_state: licenseState,
    cli_installed: cliInstalled,
    night_shift_ok: nightShiftOk,
  } = raw;
  if (typeof appVersion !== "string" || appVersion.length > 32 || !APP_VERSION_RE.test(appVersion)) {
    return null;
  }
  if (typeof osMajor !== "string" || !OS_MAJOR_RE.test(osMajor)) {
    return null;
  }
  if (typeof schedule !== "string" || !ALLOWED_SCHEDULES.has(schedule)) {
    return null;
  }
  if (typeof licenseState !== "string" || !ALLOWED_LICENSES.has(licenseState)) {
    return null;
  }
  if (typeof cliInstalled !== "boolean" || typeof nightShiftOk !== "boolean") {
    return null;
  }
  return {
    app_version: appVersion,
    os_major: osMajor,
    schedule,
    license_state: licenseState,
    cli_installed: cliInstalled,
    night_shift_ok: nightShiftOk,
  };
}

export function readTelemetry() {
  const path = telemetryFile();
  let text;
  try {
    text = readFileSync(path, "utf8");
  } catch (error) {
    if (error?.code === "ENOENT") {
      return { days: {} };
    }
    throw error;
  }
  try {
    const parsed = JSON.parse(text);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed) && parsed.days && typeof parsed.days === "object" && !Array.isArray(parsed.days)) {
      return parsed;
    }
  } catch {}
  return { days: {} };
}

function writeTelemetry(store) {
  const path = telemetryFile();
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

function incrementBucket(map, key, maxKeys = 0) {
  if (maxKeys > 0 && !Object.prototype.hasOwnProperty.call(map, key) && Object.keys(map).length >= maxKeys) {
    map.other = (map.other || 0) + 1;
    return;
  }
  map[key] = (map[key] || 0) + 1;
}

const telemetryQueues = new Map();

export async function recordTelemetryAsync(payload, day = utcToday()) {
  const path = telemetryFile();
  const prev = telemetryQueues.get(path) || Promise.resolve();
  let releaseQueue;
  const current = new Promise((resolve) => {
    releaseQueue = resolve;
  });
  const tail = prev.then(() => current, () => current);
  telemetryQueues.set(path, tail);
  await prev;
  try {
    const store = readTelemetry();
    if (!store.days || typeof store.days !== "object" || Array.isArray(store.days)) {
      store.days = {};
    }
    let bucket = store.days[day];
    if (!bucket || typeof bucket !== "object") {
      bucket = {
        pings: 0,
        app_version: {},
        os_major: {},
        schedule: {},
        license_state: {},
        cli_installed: {},
        night_shift_ok: {},
      };
      store.days[day] = bucket;
    }
    bucket.pings = (bucket.pings || 0) + 1;
    bucket.app_version = bucket.app_version || {};
    bucket.os_major = bucket.os_major || {};
    bucket.schedule = bucket.schedule || {};
    bucket.license_state = bucket.license_state || {};
    bucket.cli_installed = bucket.cli_installed || {};
    bucket.night_shift_ok = bucket.night_shift_ok || {};

    incrementBucket(bucket.app_version, payload.app_version, MAX_VERSION_KEYS_PER_DAY);
    incrementBucket(bucket.os_major, payload.os_major);
    incrementBucket(bucket.schedule, payload.schedule);
    incrementBucket(bucket.license_state, payload.license_state);
    incrementBucket(bucket.cli_installed, String(payload.cli_installed));
    incrementBucket(bucket.night_shift_ok, String(payload.night_shift_ok));

    const allDays = Object.keys(store.days).sort();
    if (allDays.length > MAX_DAYS_RETAINED) {
      for (const oldDay of allDays.slice(0, allDays.length - MAX_DAYS_RETAINED)) {
        delete store.days[oldDay];
      }
    }
    writeTelemetry(store);
    return bucket;
  } finally {
    releaseQueue();
    if (telemetryQueues.get(path) === tail) {
      telemetryQueues.delete(path);
    }
  }
}

export function summarizeTelemetry(store = readTelemetry(), { days = 30 } = {}) {
  const allDays = Object.keys(store?.days || {}).sort();
  const limit = Number.isInteger(days) && days > 0 ? days : 30;
  const selected = allDays.slice(-limit);
  const summary = {
    days: selected.length,
    from: selected[0] || null,
    to: selected[selected.length - 1] || null,
    pings: 0,
    app_version: {},
    os_major: {},
    schedule: {},
    license_state: {},
    cli_installed: {},
    night_shift_ok: {},
  };
  const categories = [
    "app_version",
    "os_major",
    "schedule",
    "license_state",
    "cli_installed",
    "night_shift_ok",
  ];
  for (const day of selected) {
    const bucket = store.days[day];
    if (!bucket || typeof bucket !== "object") {
      continue;
    }
    summary.pings += bucket.pings || 0;
    for (const cat of categories) {
      const map = bucket[cat];
      if (!map || typeof map !== "object") {
        continue;
      }
      for (const [k, v] of Object.entries(map)) {
        if (typeof v === "number" && Number.isFinite(v)) {
          summary[cat][k] = (summary[cat][k] || 0) + v;
        }
      }
    }
  }
  return summary;
}
