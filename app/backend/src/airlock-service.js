import http from "node:http";
import { readFile } from "node:fs/promises";
import { timingSafeEqual } from "node:crypto";
import process from "node:process";
import { AirlockRunner } from "./airlock-runner.js";

const port = Number(process.env.AIRLOCK_PORT || 3555);
const controlToken = (await readFile(process.env.AIRLOCK_CONTROL_TOKEN_FILE, "utf8")).trim();
const runner = new AirlockRunner();

function send(response, status, payload) {
  response.writeHead(status, {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store",
    "x-content-type-options": "nosniff",
  });
  response.end(JSON.stringify(payload));
}

function authorized(request) {
  const supplied = request.headers["x-airlock-control-token"] || "";
  const expectedBuffer = Buffer.from(controlToken);
  const suppliedBuffer = Buffer.from(supplied);
  return expectedBuffer.length === suppliedBuffer.length && timingSafeEqual(expectedBuffer, suppliedBuffer);
}

async function body(request) {
  const chunks = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > 32_768) throw new Error("Request body too large");
    chunks.push(chunk);
  }
  return chunks.length ? JSON.parse(Buffer.concat(chunks).toString("utf8")) : {};
}

const server = http.createServer(async (request, response) => {
  try {
    const url = new URL(request.url, "http://airlock.internal");
    if (request.method === "GET" && url.pathname === "/health") return send(response, 200, { status: "ok" });
    if (!authorized(request)) return send(response, 401, { error: "Unauthorized" });
    if (request.method === "GET" && url.pathname === "/status") return send(response, 200, runner.status());
    if (request.method === "GET" && url.pathname === "/inventory") {
      return send(response, 200, await runner.inventory(url.searchParams.get("direction")));
    }
    if (request.method === "POST" && url.pathname === "/push") {
      return send(response, 200, await runner.push(await body(request)));
    }
    if (request.method === "POST" && url.pathname === "/verify-proof") {
      const payload = await body(request);
      return send(response, 200, { fresh: await runner.verifyProofFresh(payload.direction, payload.inventory) });
    }
    return send(response, 404, { error: "Not found" });
  } catch (error) {
    return send(response, 409, { error: error.message });
  }
});

server.listen(port, "0.0.0.0");

process.on("SIGTERM", () => server.close(() => process.exit(0)));
process.on("SIGINT", () => server.close(() => process.exit(0)));
