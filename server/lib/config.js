import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import Stripe from "stripe";

const root = dirname(dirname(fileURLToPath(import.meta.url)));
export const envPath = join(root, ".env");

export function storeFile() {
  return process.env.WARMTH_LICENSE_STORE || join(root, "data", "licenses.sqlite");
}

export const idPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const LIFETIME_UNTIL = "9999-12-31";
export const LIFETIME_UNIX = Math.floor(Date.UTC(9999, 11, 31) / 1000);

// Finding 7: Stripe retries and reorders events. Each event id is handled
// once; ids are kept for kEventDays, longer than Stripe's 3-day retry window.
export const kEventDays = 30;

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
export function warnApiVersion(version) {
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
