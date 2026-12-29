import { createHash, createPrivateKey, randomBytes, sign, timingSafeEqual } from "node:crypto";
import { readFileSync, statSync } from "node:fs";
import { idPattern, licenseKeyPath } from "./config.js";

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
export function loadSigningKey() {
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

export function tokenBoundTo(token, installId, until) {
  return tokenPayload(token) === `ramp:${installId.toLowerCase()}:${until}`;
}

export function secretHash(secret) {
  if (typeof secret !== "string" || !/^[0-9a-f]{64}$/.test(secret)) {
    return null;
  }
  return createHash("sha256").update(secret).digest("hex");
}

export function sameHash(a, b) {
  if (typeof a !== "string" || typeof b !== "string" || a.length !== b.length) {
    return false;
  }
  return timingSafeEqual(Buffer.from(a), Buffer.from(b));
}

// A new random install secret: 64 hex characters, as the client makes.
export function newSecret() {
  return randomBytes(32).toString("hex");
}

export function utcDate(unix) {
  const date = new Date(unix * 1000);
  const month = String(date.getUTCMonth() + 1).padStart(2, "0");
  const day = String(date.getUTCDate()).padStart(2, "0");
  return `${date.getUTCFullYear()}-${month}-${day}`;
}

export function utcToday() {
  return new Date(clock() * 1000).toISOString().slice(0, 10);
}
