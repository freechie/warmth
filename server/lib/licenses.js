import { createHash, randomBytes } from "node:crypto";
import { LIFETIME_UNTIL, idPattern, kEventDays } from "./config.js";
import {
  MAX_ARCHIVED,
  MAX_HELD,
  readStoreReadonly,
  withStore,
  withStoreAsync,
} from "./store.js";
import {
  newSecret,
  sameHash,
  secretHash,
  signRamp,
  tokenBoundTo,
  utcDate,
  utcToday,
} from "./tokens.js";

export function idOf(value) {
  return typeof value === "string" ? value : value?.id || null;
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
export function liveLicense(row, installId) {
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
export function liveSubscriptions(row) {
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

export function rowInUse(row, installId) {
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
export function rowClaimed(row, installId) {
  return Boolean(row && (row.secret_hash || rowInUse(row, installId)));
}

// v5: purchases set aside because they were paid with another secret for
// an install in use (from a checkout opened before that install's row
// existed or while it was unused). Each is the buyer's own new
// subscription; it is cancelled and its payment refunded (settleHeld).
// Nothing else is touched.
export function heldList(store) {
  if (!Array.isArray(store.held)) {
    store.held = [];
  }
  return store.held;
}

export function heldEntry(subscription) {
  const held = readStoreReadonly().held;
  if (!Array.isArray(held)) {
    return null;
  }
  const entry = held.find((item) => item.subscription === subscription);
  return entry ? { ...entry } : null;
}

export async function updateHeldEntry(subscription, fields) {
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
export function heldReply(entry) {
  return entry?.status === "refunded"
    ? { error: "refunded", message: refundedMessage }
    : { error: "pending", message: pendingMessage };
}

// R1 (patch review v2): which install each Stripe subscription pays for,
// recorded when the subscription first attaches to a row. Payments and
// cancellations follow this, never an install id that may have changed
// hands since. null marks a subscription whose row was archived: its
// events are ignored.
export function subscriptionIndex(store) {
  if (store.subscriptions == null) {
    store.subscriptions = {};
  }
  return store.subscriptions;
}

// Moves a row out of the way (kept under archived for support) and stops
// routing its payment keys anywhere.
export function archiveRow(store, installId, reason) {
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
export const webClaimWindowSeconds = 24 * 60 * 60;

export function webClaims(store) {
  if (!store.web_claims || typeof store.web_claims !== "object" || Array.isArray(store.web_claims)) {
    store.web_claims = {};
  }
  return store.web_claims;
}

export function pruneWebClaims(store) {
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

export function rememberWebPaidInStore(store, session) {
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

export async function rememberWebPaid(session) {
  return withStoreAsync((store) => rememberWebPaidInStore(store, session));
}

function seatCodeList(store) {
  if (!Array.isArray(store.seat_codes)) {
    store.seat_codes = [];
  }
  return store.seat_codes;
}

export function codeHash(code) {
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
export function refreshSeats(store, customer) {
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

export async function mintSeatCodeAsync(installId, presentedHash) {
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

export async function redeemSeatAsync(installId, presentedHash, code) {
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

export async function noteEventAsync(eventId) {
  return withStoreAsync((store) => noteEventInStore(store, eventId));
}

// Each subscription's paid-through day, keyed by subscription id ("" for a
// payment without one). Rows written before this kept a single
// subscription and until; those seed the map.
export function periodsOf(row) {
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
export function settleRow(row, installId) {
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
export function noteRefundedIntent(store, paymentIntent) {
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

// v5, L1: /success hands out the token once per checkout session, and only
// within kSuccessSeconds of when this server first saw the session paid.
// After that the app gets it from /license, with its secret.
const kSuccessSeconds = 3600;

export function noteSessionCompletedInStore(store, sessionId) {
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

export async function takeSuccessDelivery(sessionId) {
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
