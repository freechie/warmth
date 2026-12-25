import { flushAlerts, listen, loadEnv, publicBase } from "./app.js";

loadEnv();
const port = Number(process.env.PORT || 8787);
const server = listen(port);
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
  setTimeout(() => process.exit(1), 10_000).unref();
  server.close(async () => {
    await flushAlerts();
    process.exit(0);
  });
  server.closeIdleConnections();
}

process.on("SIGTERM", () => shutdown("SIGTERM"));
process.on("SIGINT", () => shutdown("SIGINT"));
