// Support tasks that change the license store by hand. Run on the server;
// there is no HTTP route to any of them.
//   node admin.js grant [--keep-secret] <install-id> <YYYY-MM-DD>
//       a license outside Stripe, with a new install secret printed once
//       (see below). A row's existing secret may be a squatter's, so it is
//       replaced unless --keep-secret is given; either way its source and
//       age are printed.
//   node admin.js rebind [--force] <old-install-id> <new-install-id>
//       move a license to a Mac's new install id (its install-id file was
//       lost), once the customer is confirmed by their Stripe email. Nothing
//       is left at the old id. A new id that already has a license or a
//       Mac's secret is refused; --force archives that row first.
//   node admin.js reset-secret <install-id>
//       for a Mac that lost only its install-secret file: a new secret,
//       printed once (see below)
//   node admin.js revoke <install-id>
//   node admin.js unrevoke <install-id>
//   node admin.js alerts
//       list the alerts in server/data/alerts.jsonl (see below)
// The customer's Mac prints its install id with: warmth license id
//
// A new install secret is printed to stdout only, once, and nowhere else:
// the store keeps only its SHA-256, and nothing here logs it. Pass it to the
// customer privately; they enter it with
//   warmth license secret          (or --replace, after reset-secret)
// which reads it from the keyboard or a pipe, never the command line.
//
// Alerts for support, in server/data/alerts.jsonl (POSTed to
// SUPPORT_ALERT_WEBHOOK_URL too, when set), one per session or payment:
//   MISMATCHED-PURCHASE: someone paid with another secret for an install in
//     use. That purchase is refunded automatically; the install is untouched.
//   REFUND-FAILED: that refund failed (Stripe retries the event);
//     if it persists, refund the named session/payment by hand.
import {
  alertsFile,
  createEncryptedBackup,
  generateBackupKey,
  grantLicense,
  listAlerts,
  loadEnv,
  readTelemetry,
  rebindLicense,
  resetSecret,
  restoreEncryptedBackup,
  revokeLicense,
  summarizeTelemetry,
  telemetryFile,
  unrevokeLicense,
  verifyEncryptedBackup,
} from "./app.js";

loadEnv();
const args = process.argv.slice(2);
const command = args.shift();
const force = (command === "rebind" || command === "restore") && args[0] === "--force";
if (force) {
  args.shift();
}
const keepSecret = command === "grant" && args[0] === "--keep-secret";
if (keepSecret) {
  args.shift();
}
if (command === "alerts" && args.length === 0) {
  const alerts = listAlerts();
  for (const alert of alerts) {
    console.log(`${alert.at} ${alert.message}`);
  }
  console.log(`${alerts.length} alert${alerts.length === 1 ? "" : "s"} in ${alertsFile()}`);
  process.exit(0);
}
if (command === "backup-keygen" && args.length === 0) {
  console.log(`WARMTH_BACKUP_KEY=${generateBackupKey()}`);
  process.exit(0);
}
if (command === "backup" && args.length === 0) {
  try {
    const result = await createEncryptedBackup();
    console.log(
      `backup ok: ${result.path} (${result.installs} installs, ${result.bytes} bytes` +
        `${result.offsite ? ", uploaded offsite" : ""})`,
    );
    process.exit(0);
  } catch (error) {
    console.error(`backup failed: ${error?.message || error}`);
    process.exit(1);
  }
}
if (command === "backup-verify" && args.length === 1) {
  try {
    const info = verifyEncryptedBackup(args[0]);
    console.log(
      `backup valid: day ${info.day}, ${info.installs} installs, store=${info.store_kind}, created=${info.created_at}`,
    );
    process.exit(0);
  } catch (error) {
    console.error(`backup-verify failed: ${error?.message || error}`);
    process.exit(1);
  }
}
if (command === "restore" && args.length === 1) {
  try {
    const restored = restoreEncryptedBackup(args[0], { force });
    console.log(`restore ok: ${restored.installs} installs from ${restored.day} (${restored.created_at})`);
    process.exit(0);
  } catch (error) {
    console.error(`restore failed: ${error?.message || error}`);
    process.exit(1);
  }
}
if (command === "telemetry" && args.length <= 1) {
  const days = args[0] ? Number(args[0]) : 30;
  if (!Number.isInteger(days) || days <= 0) {
    console.error("usage: node admin.js telemetry [days]");
    process.exit(2);
  }
  const summary = summarizeTelemetry(readTelemetry(), { days });
  const range = summary.from ? `${summary.from}..${summary.to}` : "none";
  console.log(`${summary.pings} ping${summary.pings === 1 ? "" : "s"} across ${summary.days} day${summary.days === 1 ? "" : "s"} (${range}) in ${telemetryFile()}`);
  const categories = [
    ["schedule", summary.schedule],
    ["license_state", summary.license_state],
    ["cli_installed", summary.cli_installed],
    ["night_shift_ok", summary.night_shift_ok],
    ["app_version", summary.app_version],
    ["os_major", summary.os_major],
  ];
  for (const [label, map] of categories) {
    const entries = Object.entries(map).sort((a, b) => b[1] - a[1]);
    if (entries.length === 0) continue;
    console.log(`  ${label}: ${entries.map(([k, v]) => `${k}=${v}`).join(", ")}`);
  }
  process.exit(0);
}
if (command === "backup-keygen" && args.length === 0) {
  console.log(`WARMTH_BACKUP_KEY=${generateBackupKey()}`);
  process.exit(0);
}
if (command === "backup" && args.length === 0) {
  try {
    const result = await createEncryptedBackup();
    console.log(
      `backup ok: ${result.path} (${result.installs} installs, ${result.bytes} bytes` +
        `${result.offsite ? ", uploaded offsite" : ""})`,
    );
    process.exit(0);
  } catch (error) {
    console.error(`backup failed: ${error?.message || error}`);
    process.exit(1);
  }
}
if (command === "backup-verify" && args.length === 1) {
  try {
    const info = verifyEncryptedBackup(args[0]);
    console.log(
      `backup valid: day ${info.day}, ${info.installs} installs, store=${info.store_kind}, created=${info.created_at}`,
    );
    process.exit(0);
  } catch (error) {
    console.error(`backup-verify failed: ${error?.message || error}`);
    process.exit(1);
  }
}
if (command === "restore" && args.length === 1) {
  try {
    const restored = restoreEncryptedBackup(args[0], { force });
    console.log(`restore ok: ${restored.installs} installs from ${restored.day} (${restored.created_at})`);
    process.exit(0);
  } catch (error) {
    console.error(`restore failed: ${error?.message || error}`);
    process.exit(1);
  }
}
const [first, second] = args;
let result = null;
let target = first?.toLowerCase();
if (command === "grant" && first && second && args.length === 2) {
  result = grantLicense(first, second, { keepSecret });
} else if (command === "rebind" && first && second && args.length === 2) {
  result = rebindLicense(first, second, { force });
  target = second.toLowerCase();
} else if (command === "reset-secret" && first && args.length === 1) {
  result = resetSecret(first);
} else if (command === "revoke" && first && args.length === 1) {
  result = revokeLicense(first.toLowerCase());
} else if (command === "unrevoke" && first && args.length === 1) {
  result = unrevokeLicense(first.toLowerCase());
} else {
  console.error(
    "usage: node admin.js grant [--keep-secret] <install-id> <YYYY-MM-DD> |" +
      " rebind [--force] <old-id> <new-id> | reset-secret <install-id> |" +
      " revoke <install-id> | unrevoke <install-id> | alerts | telemetry [days] |" +
      " backup-keygen | backup | backup-verify <file> | restore [--force] <file>",
  );
  process.exit(2);
}
if (result == null || typeof result === "string") {
  console.error(`${command} failed: ${result || "no such install, or a bad id or date"}`);
  process.exit(1);
}
const state = result.until
  ? `licensed through ${result.until}${result.active ? "" : " (inactive)"}`
  : "no license";
console.log(`${command} ok: install ${target}, ${state}`);
if (command === "grant" && result.previous_secret) {
  const { source, at } = result.previous_secret;
  console.log(
    `${typeof result.secret === "string" ? "replaced" : "kept"} the install's secret ` +
      `(from ${source}${at ? `, set ${at}` : ""})`,
  );
}
if (typeof result.secret === "string") {
  process.stdout.write(`install secret (shown once): ${result.secret}\n`);
}
