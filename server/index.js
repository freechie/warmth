import { drainInFlight, flushAlerts, listen, loadEnv, publicBase } from "./app.js";

loadEnv();
const rawPort = process.env.PORT === undefined || process.env.PORT === "" ? "8787" : process.env.PORT;
const port = Number(rawPort);
if (!Number.isInteger(port) || port < 0 || port > 65535) {
  console.error(`invalid PORT: ${rawPort}`);
  process.exit(1);
}
const server = listen(port);
server.on("error", (error) => {
  console.error("license server failed:", error.message);
  process.exit(1);
});
server.on("listening", () => {
  console.log(`license server ${publicBase()} port ${port}`);
});

let shuttingDown = false;
function shutdown(signal) {
  if (shuttingDown) {
    return;
  }
  shuttingDown = true;
  console.log(`shutting down (${signal})`);
  setTimeout(() => process.exit(1), 35_000).unref();
  server.close(async () => {
    await drainInFlight();
    await flushAlerts();
    process.exit(0);
  });
  server.closeIdleConnections();
}

process.on("SIGTERM", () => shutdown("SIGTERM"));
process.on("SIGINT", () => shutdown("SIGINT"));
