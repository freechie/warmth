import { createCipheriv, createDecipheriv, randomBytes } from "node:crypto";
import {
  closeSync,
  existsSync,
  fsyncSync,
  mkdirSync,
  openSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  writeSync,
} from "node:fs";
import { basename, dirname, join } from "node:path";
import { gunzipSync, gzipSync } from "node:zlib";
import { storeFile } from "./config.js";
import { isSqliteStore, readStore, readStoreReadonly, writeStore } from "./store.js";
import { readTelemetry } from "./telemetry.js";
import { utcToday } from "./tokens.js";

const BACKUP_MAGIC = Buffer.from("WMBK\x01", "binary");
const BACKUP_AAD = Buffer.from("warmth-backup-v1", "utf8");
const IV_BYTES = 12;
const TAG_BYTES = 16;
const BACKUP_FILE_RE = /^licenses-([0-9]{4}-[0-9]{2}-[0-9]{2})\.wmbak$/;
const DEFAULT_RETENTION_DAYS = 30;
const CHECK_INTERVAL_MS = 60 * 60 * 1000;

export function generateBackupKey() {
  return randomBytes(32).toString("hex");
}

export function parseBackupKey(raw = process.env.WARMTH_BACKUP_KEY) {
  if (raw === undefined || raw === null || String(raw).trim() === "") {
    return null;
  }
  const trimmed = String(raw).trim();
  if (!/^[0-9a-f]{64}$/i.test(trimmed)) {
    throw new Error("WARMTH_BACKUP_KEY must be 64 hex characters (32 bytes)");
  }
  return Buffer.from(trimmed, "hex");
}

export function backupDir() {
  return process.env.WARMTH_BACKUP_DIR || join(dirname(storeFile()), "backups");
}

export function backupRetentionDays() {
  const raw = process.env.WARMTH_BACKUP_RETENTION_DAYS;
  if (raw === undefined || raw === "") {
    return DEFAULT_RETENTION_DAYS;
  }
  const parsed = Number(raw);
  if (!Number.isInteger(parsed) || parsed < 1 || parsed > 3650) {
    return DEFAULT_RETENTION_DAYS;
  }
  return parsed;
}

export function encryptBackupBuffer(snapshot, keyBuf) {
  if (!Buffer.isBuffer(keyBuf) || keyBuf.length !== 32) {
    throw new Error("backup encryption requires a 32-byte key");
  }
  const iv = randomBytes(IV_BYTES);
  const compressed = gzipSync(Buffer.from(JSON.stringify(snapshot), "utf8"));
  const cipher = createCipheriv("aes-256-gcm", keyBuf, iv);
  cipher.setAAD(BACKUP_AAD);
  const encrypted = Buffer.concat([cipher.update(compressed), cipher.final()]);
  const tag = cipher.getAuthTag();
  return Buffer.concat([BACKUP_MAGIC, iv, tag, encrypted]);
}

export function decryptBackupBuffer(buffer, keyBuf) {
  if (!Buffer.isBuffer(keyBuf) || keyBuf.length !== 32) {
    throw new Error("backup decryption requires a 32-byte key");
  }
  const minLength = BACKUP_MAGIC.length + IV_BYTES + TAG_BYTES + 1;
  if (!Buffer.isBuffer(buffer) || buffer.length < minLength) {
    throw new Error("backup file is truncated or malformed");
  }
  if (!buffer.subarray(0, BACKUP_MAGIC.length).equals(BACKUP_MAGIC)) {
    throw new Error("backup file header is unrecognized");
  }
  const ivStart = BACKUP_MAGIC.length;
  const tagStart = ivStart + IV_BYTES;
  const cipherStart = tagStart + TAG_BYTES;
  const iv = buffer.subarray(ivStart, tagStart);
  const tag = buffer.subarray(tagStart, cipherStart);
  const ciphertext = buffer.subarray(cipherStart);

  const decipher = createDecipheriv("aes-256-gcm", keyBuf, iv);
  decipher.setAAD(BACKUP_AAD);
  decipher.setAuthTag(tag);
  let compressed;
  try {
    compressed = Buffer.concat([decipher.update(ciphertext), decipher.final()]);
  } catch {
    throw new Error("backup decryption failed (wrong key or tampered file)");
  }
  let snapshot;
  try {
    snapshot = JSON.parse(gunzipSync(compressed).toString("utf8"));
  } catch {
    throw new Error("backup payload is corrupted");
  }
  if (
    !snapshot ||
    snapshot.format !== 1 ||
    !snapshot.store ||
    typeof snapshot.store !== "object" ||
    !snapshot.store.installs ||
    typeof snapshot.store.installs !== "object" ||
    Array.isArray(snapshot.store.installs)
  ) {
    throw new Error("backup schema is invalid");
  }
  return snapshot;
}

function writeAtomic0600(filePath, buffer) {
  mkdirSync(dirname(filePath), { recursive: true });
  const tmp = `${filePath}.${process.pid}.${randomBytes(4).toString("hex")}.tmp`;
  let fd = -1;
  try {
    fd = openSync(tmp, "wx", 0o600);
    writeSync(fd, buffer, 0, buffer.length, 0);
    fsyncSync(fd);
    closeSync(fd);
    fd = -1;
    renameSync(tmp, filePath);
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

export function pruneOldBackups(dir = backupDir(), retentionDays = backupRetentionDays()) {
  let entries;
  try {
    entries = readdirSync(dir);
  } catch (error) {
    if (error?.code === "ENOENT") {
      return [];
    }
    throw error;
  }
  const matched = entries.filter((name) => BACKUP_FILE_RE.test(name)).sort();
  if (matched.length <= retentionDays) {
    return [];
  }
  const toDelete = matched.slice(0, matched.length - retentionDays);
  for (const name of toDelete) {
    rmSync(join(dir, name), { force: true });
  }
  return toDelete;
}

export async function pushBackupOffsite(filePath, buffer) {
  const hook = process.env.WARMTH_BACKUP_WEBHOOK_URL?.trim();
  if (!hook) {
    return { pushed: false };
  }
  const headers = {
    "Content-Type": "application/octet-stream",
    "X-Warmth-Backup-File": basename(filePath),
  };
  const token = process.env.WARMTH_BACKUP_WEBHOOK_TOKEN?.trim();
  if (token) {
    headers.Authorization = `Bearer ${token}`;
  }
  const response = await fetch(hook, {
    method: "POST",
    headers,
    body: buffer,
    signal: AbortSignal.timeout(15_000),
  });
  if (!response.ok) {
    throw new Error(`offsite backup upload failed: HTTP ${response.status}`);
  }
  return { pushed: true, status: response.status };
}

export async function createEncryptedBackup({
  day = utcToday(),
  key = process.env.WARMTH_BACKUP_KEY,
  dir = backupDir(),
  retentionDays = backupRetentionDays(),
  pushOffsite = true,
} = {}) {
  const keyBuf = parseBackupKey(key);
  if (!keyBuf) {
    throw new Error("WARMTH_BACKUP_KEY is not set");
  }
  const store = readStore({ clone: true });
  let telemetry = null;
  try {
    telemetry = readTelemetry();
  } catch {}
  const createdAt = new Date().toISOString();
  const snapshot = {
    format: 1,
    created_at: createdAt,
    day,
    store_kind: isSqliteStore(storeFile()) ? "sqlite" : "json",
    store,
    telemetry,
  };
  const encrypted = encryptBackupBuffer(snapshot, keyBuf);
  const filePath = join(dir, `licenses-${day}.wmbak`);
  writeAtomic0600(filePath, encrypted);
  const pruned = pruneOldBackups(dir, retentionDays);
  let offsite = { pushed: false };
  if (pushOffsite) {
    offsite = await pushBackupOffsite(filePath, encrypted);
  }
  return {
    path: filePath,
    bytes: encrypted.length,
    day,
    created_at: createdAt,
    installs: Object.keys(store.installs || {}).length,
    pruned: pruned.length,
    offsite: offsite.pushed,
  };
}

export function verifyEncryptedBackup(filePath, { key = process.env.WARMTH_BACKUP_KEY } = {}) {
  const keyBuf = parseBackupKey(key);
  if (!keyBuf) {
    throw new Error("WARMTH_BACKUP_KEY is not set");
  }
  const buffer = readFileSync(filePath);
  const snapshot = decryptBackupBuffer(buffer, keyBuf);
  return {
    format: snapshot.format,
    created_at: snapshot.created_at,
    day: snapshot.day,
    store_kind: snapshot.store_kind,
    installs: Object.keys(snapshot.store.installs || {}).length,
    has_telemetry: Boolean(snapshot.telemetry && Object.keys(snapshot.telemetry.days || {}).length > 0),
  };
}

export function restoreEncryptedBackup(
  filePath,
  { key = process.env.WARMTH_BACKUP_KEY, force = false } = {},
) {
  const keyBuf = parseBackupKey(key);
  if (!keyBuf) {
    throw new Error("WARMTH_BACKUP_KEY is not set");
  }
  const buffer = readFileSync(filePath);
  const snapshot = decryptBackupBuffer(buffer, keyBuf);
  const current = readStoreReadonly();
  const existingCount = Object.keys(current.installs || {}).length;
  if (existingCount > 0 && !force) {
    throw new Error(
      `live store already has ${existingCount} install${existingCount === 1 ? "" : "s"}; pass --force to overwrite`,
    );
  }
  writeStore(snapshot.store);
  return {
    day: snapshot.day,
    created_at: snapshot.created_at,
    installs: Object.keys(snapshot.store.installs || {}).length,
  };
}

export function startDailyBackupScheduler() {
  let keyBuf;
  try {
    keyBuf = parseBackupKey();
  } catch (error) {
    console.error(`daily backup disabled: ${error.message}`);
    return { stop() {} };
  }
  if (!keyBuf) {
    return { stop() {} };
  }
  let inFlight = false;
  const check = async () => {
    if (inFlight) {
      return;
    }
    const day = utcToday();
    const expected = join(backupDir(), `licenses-${day}.wmbak`);
    if (existsSync(expected)) {
      return;
    }
    inFlight = true;
    try {
      const result = await createEncryptedBackup({ day });
      console.log(
        `daily encrypted backup ok: ${result.path} (${result.installs} installs, ${result.bytes} bytes)`,
      );
    } catch (error) {
      console.error(`daily encrypted backup failed: ${error?.message || error}`);
    } finally {
      inFlight = false;
    }
  };
  void check();
  const timer = setInterval(() => {
    void check();
  }, CHECK_INTERVAL_MS);
  timer.unref();
  return {
    stop() {
      clearInterval(timer);
    },
  };
}
