import { randomBytes } from "node:crypto";
import {
  closeSync,
  fsyncSync,
  openSync,
  readFileSync,
  renameSync,
  rmSync,
  writeSync,
} from "node:fs";
import Stripe from "stripe";
import { envPath, loadEnv, stripeApiVersion } from "./app.js";

function writeEnv(values) {
  let existing = "";
  try {
    existing = readFileSync(envPath, "utf8");
  } catch (error) {
    if (error.code !== "ENOENT") {
      throw error;
    }
  }
  const remaining = new Map(Object.entries(values));
  const lines = existing
    ? existing.split(/\r?\n/).filter((line, index, arr) => index < arr.length - 1 || line !== "")
    : [];
  const merged = lines.map((line) => {
    const match = line.match(/^([A-Z0-9_]+)=/);
    if (match && remaining.has(match[1])) {
      const key = match[1];
      const value = remaining.get(key);
      if (typeof value === "string" && /[\r\n]/.test(value)) {
        throw new Error(`refusing to write multiline value for ${key}`);
      }
      remaining.delete(key);
      return `${key}=${value}`;
    }
    return line;
  });
  for (const [key, value] of remaining.entries()) {
    if (typeof value === "string" && /[\r\n]/.test(value)) {
      throw new Error(`refusing to write multiline value for ${key}`);
    }
    merged.push(`${key}=${value}`);
  }
  const tmp = `${envPath}.${process.pid}.${randomBytes(4).toString("hex")}.tmp`;
  const data = `${merged.join("\n")}\n`;
  let fd = -1;
  try {
    fd = openSync(tmp, "wx", 0o600);
    writeSync(fd, data, null, "utf8");
    fsyncSync(fd);
    closeSync(fd);
    fd = -1;
    renameSync(tmp, envPath);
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

loadEnv();
const key = process.env.STRIPE_SECRET_KEY;
if (!key) {
  console.error("Set STRIPE_SECRET_KEY to a test secret key, then re-run.");
  process.exit(1);
}

const stripeOptions = { apiVersion: stripeApiVersion };
if (process.env.STRIPE_API_HOST) {
  stripeOptions.host = process.env.STRIPE_API_HOST;
  stripeOptions.port = Number(process.env.STRIPE_API_PORT || 12111);
  stripeOptions.protocol = "http";
}
const stripe = new Stripe(key, stripeOptions);
const cents = Number(process.env.STRIPE_PRICE_CENTS || process.env.STRIPE_ANNUAL_CENTS || 2000);
if (!Number.isSafeInteger(cents) || cents <= 0) {
  console.error("STRIPE_PRICE_CENTS must be a positive integer.");
  process.exit(1);
}
const base = (process.env.PUBLIC_BASE_URL || "http://127.0.0.1:8787").replace(
  /\/$/,
  "",
);

let product = null;
for await (const item of stripe.products.list({ limit: 100, active: true })) {
  if (item.metadata?.warmth === "ramp") {
    product = item;
    break;
  }
}
if (!product) {
  product = await stripe.products.create({
    name: "Warmth Pro",
    metadata: { warmth: "ramp" },
  });
}

let price = null;
for await (const item of stripe.prices.list({
  product: product.id,
  active: true,
  limit: 100,
})) {
  if (!item.recurring && item.currency === "usd" && item.unit_amount === cents) {
    price = item;
    break;
  }
}
if (!price) {
  price = await stripe.prices.create({
    product: product.id,
    currency: "usd",
    unit_amount: cents,
  });
}

let webhookSecret = process.env.STRIPE_WEBHOOK_SECRET || "";
if (base.startsWith("https://")) {
  const targetUrl = `${base}/webhook`;
  let match = null;
  for await (const entry of stripe.webhookEndpoints.list({ limit: 100 })) {
    if (entry.url === targetUrl) {
      match = entry;
      break;
    }
  }
  if (match) {
    if (!webhookSecret) {
      console.warn(`webhook endpoint already exists for ${targetUrl}; keeping STRIPE_WEBHOOK_SECRET`);
    }
  } else {
    const endpoint = await stripe.webhookEndpoints.create({
      url: targetUrl,
      // Event payloads in the version the server is pinned to.
      api_version: stripeApiVersion,
      enabled_events: [
        "checkout.session.completed",
        "checkout.session.async_payment_succeeded",
        "charge.refunded",
        "charge.dispute.created",
      ],
    });
    webhookSecret = endpoint.secret || webhookSecret;
  }
}

writeEnv({
  STRIPE_SECRET_KEY: key,
  STRIPE_WEBHOOK_SECRET: webhookSecret,
  STRIPE_PRICE_ID: price.id,
  STRIPE_PRICE_CENTS: String(cents),
  PUBLIC_BASE_URL: base,
  WARMTH_LICENSE_KEY: process.env.WARMTH_LICENSE_KEY || "",
  PORT: process.env.PORT || "8787",
});

console.log(`product ${product.id}`);
console.log(`price ${price.id} ${cents} cents one-time`);
if (!base.startsWith("https://")) {
  console.log(
    "Local webhook: stripe listen --events checkout.session.completed,checkout.session.async_payment_succeeded,charge.refunded,charge.dispute.created" +
      " --forward-to localhost:8787/webhook" +
      ` (its "Ready" line must name API version ${stripeApiVersion})`,
  );
}
