import https from "node:https";

const request = https.get(
  { hostname: "127.0.0.1", port: 3443, path: "/api/health", rejectUnauthorized: false, timeout: 3_000 },
  (response) => process.exit(response.statusCode === 200 ? 0 : 1),
);
request.on("error", () => process.exit(1));
request.on("timeout", () => request.destroy(new Error("timeout")));
