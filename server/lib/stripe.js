import { randomBytes } from "node:crypto";
import { LIFETIME_UNIX, idPattern } from "./config.js";
import {
  codeHash,
  heldEntry,
  idOf,
  liveSubscriptions,
  noteRefundedIntent,
  periodsOf,
  refreshSeats,
  rememberPaid,
  rememberWebPaid,
  settleRow,
  subscriptionIndex,
  updateHeldEntry,
  webClaimWindowSeconds,
  webClaims,
} from "./licenses.js";
import { pendingStoreQueues, raiseAlert, withStoreAsync } from "./store.js";

export async function settleHeldPayment(stripe, purchaseKey, { session = null, hooks = null } = {}) {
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

export async function issueWebClaimCodeAsync(session) {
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
    const pending = [...inFlightSessions.values(), ...pendingStoreQueues()];
    if (pending.length === 0) {
      return;
    }
    await Promise.allSettled(pending);
  }
}
