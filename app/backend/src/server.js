import https from "node:https";
import { randomUUID } from "node:crypto";
import process from "node:process";
import { setTimeout as delay } from "node:timers/promises";
import { VaultClient } from "./vault.js";
import { DatabaseManager } from "./database.js";
import { CertificateManager } from "./certificates.js";
import { createEnvelope, envelopePrefixFor, parseEnvelope } from "./envelope.js";
import { AirlockGateway } from "./airlock-gateway.js";

const config = {
  port: Number(process.env.BACKEND_PORT || 3443),
  vaultAddress: process.env.VAULT_ADDR || "http://vault-oss:8200",
  approleFile: process.env.VAULT_APPROLE_FILE || "/run/vault-bootstrap/vault-oss-approle.json",
  enterpriseVaultAddress: process.env.VAULT_ENT_ADDR || null,
  enterpriseNamespace: process.env.VAULT_ENT_NAMESPACE || "app-production",
  enterpriseApproleFile: process.env.VAULT_ENT_APPROLE_FILE || null,
  ossControllerFile: process.env.VAULT_OSS_CONTROLLER_FILE || null,
  enterpriseControllerFile: process.env.VAULT_ENT_CONTROLLER_FILE || null,
  airlockAddress: process.env.AIRLOCK_ADDR || "http://airlock:3555",
  airlockControlTokenFile: process.env.AIRLOCK_CONTROL_TOKEN_FILE || "/run/airlock-control/token",
  postgresHost: process.env.POSTGRES_HOST || "postgres",
  postgresDatabase: process.env.POSTGRES_DATABASE || "changing_locks",
};

const metrics = {
  startedAt: new Date().toISOString(),
  requests: 0,
  errors: 0,
  databaseRotations: 0,
  databaseRevocations: 0,
  certificateReloads: 0,
  transitEncryptions: 0,
  transitDecryptions: 0,
  transitProofs: 0,
  recordsMigrated: 0,
  lockCutovers: 0,
  airlockRuns: 0,
  airlockVersions: 0,
};

const vault = new VaultClient({
  address: config.vaultAddress,
  approleFile: config.approleFile,
  label: "vault-oss",
});
const enterpriseVault = config.enterpriseVaultAddress && config.enterpriseApproleFile
  ? new VaultClient({
      address: config.enterpriseVaultAddress,
      approleFile: config.enterpriseApproleFile,
      namespace: config.enterpriseNamespace,
      label: "vault-ent",
    })
  : null;
const ossController = new VaultClient({
  address: config.vaultAddress,
  approleFile: config.ossControllerFile,
  label: "controller-oss",
});
const enterpriseController = new VaultClient({
  address: config.enterpriseVaultAddress,
  approleFile: config.enterpriseControllerFile,
  namespace: config.enterpriseNamespace,
  label: "controller-ent",
});

const database = new DatabaseManager({
  vault,
  host: config.postgresHost,
  database: config.postgresDatabase,
  metrics,
});
const certificates = new CertificateManager({ vault, metrics });
let appConfig;
let ossConfig;
let server;
let enterpriseConfig;
let migrationState = {
  version: 4,
  pki: "oss",
  database: "oss",
  transitWrites: "oss",
  kv: "oss",
  ossRetired: false,
  enterpriseClientDisabled: false,
  direction: "to-enterprise",
  airlockRunId: null,
  updatedAt: null,
};
let airlockProof = null;
let enterpriseReadiness = {
  configured: Boolean(enterpriseVault),
  connected: false,
  checkedAt: null,
  error: enterpriseVault ? null : "Enterprise client is not configured",
};

async function validateEnterprise({ reactivate = false } = {}) {
  if (!enterpriseVault) return enterpriseReadiness;
  if (reactivate) enterpriseVault.activate();
  try {
    const targetConfig = await enterpriseVault.readConfig();
    enterpriseConfig = targetConfig;
    enterpriseReadiness = {
      configured: true,
      connected: true,
      checkedAt: new Date().toISOString(),
      namespace: enterpriseVault.namespace,
      environment: targetConfig.environment,
      targetVault: targetConfig.active_vault,
      error: null,
    };
  } catch (error) {
    enterpriseReadiness = {
      configured: true,
      connected: false,
      checkedAt: new Date().toISOString(),
      namespace: enterpriseVault.namespace,
      error: error.message,
    };
  }
  return enterpriseReadiness;
}

function normalizeMigrationState(raw = {}) {
  return {
    version: Number(raw.version || 1),
    pki: raw.pki || "oss",
    database: raw.database || "oss",
    transitWrites: raw.transit_writes || raw.transitWrites || "oss",
    kv: raw.kv || "oss",
    ossRetired: raw.oss_retired === true || raw.oss_retired === "true" || raw.ossRetired === true,
    enterpriseClientDisabled:
      raw.enterprise_client_disabled === true ||
      raw.enterprise_client_disabled === "true" ||
      raw.enterpriseClientDisabled === true ||
      raw.enterprise_retired === true ||
      raw.enterprise_retired === "true" ||
      raw.enterpriseRetired === true,
    direction: raw.direction || "to-enterprise",
    airlockRunId: raw.airlock_run_id || raw.airlockRunId || null,
    updatedAt: raw.updated_at || raw.updatedAt || null,
  };
}

function serializeMigrationState(state) {
  return {
    version: state.version,
    pki: state.pki,
    database: state.database,
    transit_writes: state.transitWrites,
    kv: state.kv,
    oss_retired: state.ossRetired,
    enterprise_client_disabled: state.enterpriseClientDisabled,
    direction: state.direction,
    airlock_run_id: state.airlockRunId,
    updated_at: state.updatedAt,
  };
}

async function persistMigrationState(patch) {
  const next = { ...migrationState, ...patch, version: 4, updatedAt: new Date().toISOString() };
  await Promise.all([ossController, enterpriseController]
    .map((client) => client.writeMigrationState(serializeMigrationState(next))));
  migrationState = next;
  return migrationState;
}

const airlock = new AirlockGateway({
  address: config.airlockAddress,
  controlTokenFile: config.airlockControlTokenFile,
});

function validateRunId(runId) {
  if (typeof runId !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(runId)) {
    throw new Error("A valid AirLock proof runId is required");
  }
  return runId;
}

function proofController(direction) {
  return direction === "to-enterprise" ? enterpriseController : ossController;
}

async function readAirlockProof(direction, runId) {
  return proofController(direction).readAirlockProof(validateRunId(runId));
}

async function requireAirlockProof(direction, runId) {
  const proof = await readAirlockProof(direction, runId);
  if (proof?.runId !== runId || !proof.verified || proof.direction !== direction) {
    throw new Error(`Immutable AirLock proof ${runId} is not valid for ${direction}`);
  }
  if (!await airlock.verifyProofFresh(direction, proof.inventory)) {
    throw new Error("AirLock proof is stale because source KV changed; run AirLock again");
  }
  airlockProof = proof;
  return proof;
}

async function loadMigrationState() {
  const candidates = [];
  for (const client of [ossController, enterpriseController]) {
    if (!client) continue;
    try {
      candidates.push(normalizeMigrationState(await client.readMigrationState()));
    } catch (error) {
      console.error(`Could not read migration state from ${client.label}: ${error.message}`);
    }
  }
  if (!candidates.length) throw new Error("No persisted migration state is readable");
  candidates.sort((a, b) => Date.parse(b.updatedAt || 0) - Date.parse(a.updatedAt || 0));
  return candidates[0];
}

function clientForAuthority(authority) {
  if (authority === "enterprise" && enterpriseVault) return enterpriseVault;
  return vault;
}

function requireStage(field, expected, message) {
  if (migrationState[field] !== expected) throw new Error(message);
}

function sendJson(response, status, payload) {
  response.writeHead(status, {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store",
    "x-content-type-options": "nosniff",
  });
  response.end(JSON.stringify(payload));
}

async function readJson(request) {
  const chunks = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > 32_768) throw new Error("Request body too large");
    chunks.push(chunk);
  }
  return chunks.length ? JSON.parse(Buffer.concat(chunks).toString("utf8")) : {};
}

function validateItem(body) {
  if (typeof body.name !== "string" || !body.name.trim() || body.name.length > 100) {
    throw new Error("Name must be between 1 and 100 characters");
  }
  if (typeof body.value !== "string" || !body.value || body.value.length > 4096) {
    throw new Error("Value must be between 1 and 4096 characters");
  }
  return { name: body.name.trim(), value: body.value };
}

async function encryptValue(value) {
  const authority = migrationState.transitWrites;
  const target = clientForAuthority(authority);
  const ciphertext = await target.encrypt(value);
  metrics.transitEncryptions += 1;
  return createEnvelope({
    cluster: target.label,
    namespace: target.namespace || "root",
    keyName: "customer-data",
    ciphertext,
  });
}

async function decryptValue(envelope) {
  if (!envelope) return null;
  const parsed = parseEnvelope(envelope);
  if (parsed.keyName !== "customer-data") {
    throw new Error("No route for ciphertext source");
  }
  const target = parsed.cluster === "vault-oss"
    ? vault
    : parsed.cluster === "vault-ent" && parsed.namespace === config.enterpriseNamespace
      ? enterpriseVault
      : null;
  if (!target) throw new Error("No route for ciphertext source");
  const value = await target.decrypt(parsed.ciphertext);
  metrics.transitDecryptions += 1;
  return { value, source: parsed.cluster, keyVersion: parsed.keyVersion };
}

async function encryptedCounts() {
  const result = await database.query(
    `SELECT count(*)::int AS total,
      count(*) FILTER (WHERE encrypted_value LIKE $1)::int AS oss_encrypted,
      count(*) FILTER (WHERE encrypted_value LIKE $2)::int AS enterprise_encrypted
     FROM demo_items`,
    [`${envelopePrefixFor("vault-oss")}%`, `${envelopePrefixFor("vault-ent")}%`],
  );
  return result.rows[0];
}

async function migrateRecords({ source, target, batchSize = 25 }) {
  requireStage("transitWrites", target, `Switch Transit writes to ${target} before migrating records`);
  const sourceCluster = source === "enterprise" ? "vault-ent" : "vault-oss";
  const targetClient = clientForAuthority(target);
  const rows = await database.query(
    "SELECT id, encrypted_value FROM demo_items WHERE encrypted_value LIKE $1 ORDER BY id LIMIT $2",
    [`${envelopePrefixFor(sourceCluster)}%`, batchSize],
  );
  let migrated = 0;
  for (const row of rows.rows) {
    const decrypted = await decryptValue(row.encrypted_value);
    const ciphertext = await targetClient.encrypt(decrypted.value);
    metrics.transitEncryptions += 1;
    const targetEnvelope = createEnvelope({
      cluster: targetClient.label,
      namespace: targetClient.namespace || "root",
      keyName: "customer-data",
      ciphertext,
    });
    const update = await database.query(
      "UPDATE demo_items SET encrypted_value = $1 WHERE id = $2 AND encrypted_value = $3",
      [targetEnvelope, row.id, row.encrypted_value],
    );
    migrated += update.rowCount;
  }
  metrics.recordsMigrated += migrated;
  return { migrated, counts: await encryptedCounts() };
}

async function listItems() {
  const result = await database.query(
    "SELECT id, name, encrypted_value, created_at FROM demo_items ORDER BY id DESC LIMIT 100",
  );
  return Promise.all(result.rows.map(async (row) => {
    const decrypted = await decryptValue(row.encrypted_value);
    return {
      id: row.id,
      name: row.name,
      value: decrypted?.value ?? null,
      encryption: decrypted ? { source: decrypted.source, keyVersion: decrypted.keyVersion } : null,
      createdAt: row.created_at,
    };
  }));
}

async function statusPayload() {
  const counts = await encryptedCounts();
  const locksOnEnterprise = [migrationState.pki, migrationState.database, migrationState.transitWrites, migrationState.kv]
    .every((value) => value === "enterprise");
  const locksOnOss = [migrationState.pki, migrationState.database, migrationState.transitWrites, migrationState.kv]
    .every((value) => value === "oss");
  const enterpriseComplete = locksOnEnterprise && counts.oss_encrypted === 0;
  const ossComplete = locksOnOss && counts.enterprise_encrypted === 0;
  return {
    status: "operational",
    app: { name: appConfig.app_name, environment: appConfig.environment, activeVault: appConfig.active_vault },
    vault: vault.status(),
    trustPlanes: {
      oss: {
        ...vault.status(),
        role: migrationState.ossRetired ? "retired" : ossComplete ? "active" : enterpriseComplete ? "legacy" : "source",
      },
      enterprise: {
        ...(enterpriseVault?.status() || { namespace: config.enterpriseNamespace }),
        ...enterpriseReadiness,
        role: migrationState.enterpriseClientDisabled ? "client-disabled" : enterpriseComplete ? "active" : ossComplete ? "available" : "target",
      },
    },
    database: database.status(),
    pki: certificates.status(),
    transit: {
      key: appConfig.transit_key,
      source: migrationState.transitWrites === "enterprise" ? "vault-ent" : "vault-oss",
      envelope: migrationState.transitWrites === "enterprise"
        ? `vault-transit://vault-ent/${config.enterpriseNamespace}/customer-data/…`
        : "vault-transit://vault-oss/root/customer-data/…",
      totalRecords: counts.total,
      ossEncryptedRecords: counts.oss_encrypted,
      enterpriseEncryptedRecords: counts.enterprise_encrypted,
    },
    migration: {
      ...migrationState,
      complete: enterpriseComplete || ossComplete,
      enterpriseComplete,
      ossComplete,
      canRetireOss: enterpriseComplete && !migrationState.ossRetired,
      canDisableEnterpriseClient: ossComplete && !migrationState.enterpriseClientDisabled,
      namespace: config.enterpriseNamespace,
    },
    airlock: {
      ...airlock.status(),
      proof: airlockProof,
    },
    metrics,
  };
}

async function route(request, response) {
  const url = new URL(request.url, "https://backend.local");

  if (request.method === "GET" && url.pathname === "/api/health") {
    return sendJson(response, 200, { status: "ok" });
  }
  if (request.method === "GET" && url.pathname === "/api/status") {
    return sendJson(response, 200, await statusPayload());
  }
  if (request.method === "GET" && url.pathname === "/api/items") {
    return sendJson(response, 200, { items: await listItems() });
  }
  if (request.method === "POST" && url.pathname === "/api/items") {
    const item = validateItem(await readJson(request));
    const envelope = await encryptValue(item.value);
    const result = await database.query(
      "INSERT INTO demo_items (name, encrypted_value) VALUES ($1, $2) RETURNING id",
      [item.name, envelope],
    );
    return sendJson(response, 201, {
      id: result.rows[0].id,
      encryption: { source: migrationState.transitWrites === "enterprise" ? "vault-ent" : "vault-oss" },
    });
  }

  const itemMatch = url.pathname.match(/^\/api\/items\/(\d+)$/);
  if (itemMatch && request.method === "PUT") {
    const item = validateItem(await readJson(request));
    const envelope = await encryptValue(item.value);
    const result = await database.query(
      "UPDATE demo_items SET name = $1, encrypted_value = $2 WHERE id = $3 RETURNING id",
      [item.name, envelope, itemMatch[1]],
    );
    if (!result.rowCount) return sendJson(response, 404, { error: "Item not found" });
    return sendJson(response, 200, {
      id: result.rows[0].id,
      encryption: { source: migrationState.transitWrites === "enterprise" ? "vault-ent" : "vault-oss" },
    });
  }
  if (itemMatch && request.method === "DELETE") {
    const result = await database.query("DELETE FROM demo_items WHERE id = $1", [itemMatch[1]]);
    if (!result.rowCount) return sendJson(response, 404, { error: "Item not found" });
    return sendJson(response, 200, { deleted: true });
  }
  if (request.method === "POST" && url.pathname === "/api/actions/rotate-database") {
    await database.rotate();
    return sendJson(response, 200, { database: database.status() });
  }
  if (request.method === "POST" && url.pathname === "/api/actions/renew-certificate") {
    await certificates.renew(server);
    return sendJson(response, 200, { pki: certificates.status() });
  }
  if (request.method === "POST" && url.pathname === "/api/actions/test-transit") {
    const probe = `transit-proof-${randomUUID()}`;
    const envelope = await encryptValue(probe);
    const decrypted = await decryptValue(envelope);
    if (decrypted?.value !== probe) throw new Error("Transit round-trip verification failed");
    metrics.transitProofs += 1;
    return sendJson(response, 200, {
      verified: true,
      source: decrypted.source,
      keyVersion: decrypted.keyVersion,
      testedAt: new Date().toISOString(),
    });
  }
  if (request.method === "POST" && url.pathname === "/api/actions/validate-enterprise") {
    const readiness = await validateEnterprise({ reactivate: true });
    if (readiness.connected && migrationState.enterpriseClientDisabled) {
      await persistMigrationState({ enterpriseClientDisabled: false, direction: "to-enterprise" });
    }
    return sendJson(response, readiness.connected ? 200 : 503, { enterprise: readiness });
  }
  if (request.method === "GET" && url.pathname === "/api/airlock/inventory") {
    const direction = url.searchParams.get("direction") || migrationState.direction;
    return sendJson(response, 200, await airlock.inventory(direction));
  }
  if (request.method === "POST" && url.pathname === "/api/airlock/push") {
    const body = await readJson(request);
    const result = await airlock.push({
      direction: body.direction || migrationState.direction,
      history: body.history || "current",
      paths: body.paths || null,
    });
    if (!result.proofStored) throw new Error("AirLock worker did not persist immutable proof evidence");
    airlockProof = result;
    await persistMigrationState({ airlockRunId: result.runId, direction: result.direction });
    metrics.airlockRuns += 1;
    metrics.airlockVersions += result.versionsWritten;
    return sendJson(response, 200, result);
  }
  if (request.method === "POST" && url.pathname === "/api/migration/cutover-pki") {
    await validateEnterprise({ reactivate: true });
    if (!enterpriseReadiness.connected) throw new Error("Enterprise target is unavailable");
    if (migrationState.enterpriseClientDisabled) {
      await persistMigrationState({ enterpriseClientDisabled: false, direction: "to-enterprise" });
    }
    if (migrationState.pki !== "enterprise") {
      certificates.setVault(enterpriseVault);
      await certificates.renew(server);
      await persistMigrationState({ pki: "enterprise", direction: "to-enterprise" });
      metrics.lockCutovers += 1;
    }
    return sendJson(response, 200, { migration: migrationState, pki: certificates.status() });
  }
  if (request.method === "POST" && url.pathname === "/api/migration/cutover-database") {
    requireStage("pki", "enterprise", "Move PKI before the database lock");
    if (migrationState.database !== "enterprise") {
      await database.rotate(enterpriseVault);
      await persistMigrationState({ database: "enterprise" });
      metrics.lockCutovers += 1;
    }
    return sendJson(response, 200, { migration: migrationState, database: database.status() });
  }
  if (request.method === "POST" && url.pathname === "/api/migration/cutover-transit") {
    requireStage("database", "enterprise", "Move the database lock before Transit writes");
    if (migrationState.transitWrites !== "enterprise") {
      await persistMigrationState({ transitWrites: "enterprise" });
      metrics.lockCutovers += 1;
    }
    return sendJson(response, 200, { migration: migrationState, transit: { source: "vault-ent" } });
  }
  if (request.method === "POST" && url.pathname === "/api/migration/migrate-records") {
    const body = await readJson(request);
    const batchSize = Math.min(100, Math.max(1, Number(body.batchSize || 25)));
    return sendJson(response, 200, await migrateRecords({ source: "oss", target: "enterprise", batchSize }));
  }
  if (request.method === "POST" && url.pathname === "/api/migration/cutover-kv") {
    requireStage("transitWrites", "enterprise", "Switch Transit writes before KV authority");
    const counts = await encryptedCounts();
    if (counts.oss_encrypted !== 0) throw new Error("Migrate every OSS ciphertext before moving KV authority");
    if (migrationState.kv !== "enterprise") {
      const body = await readJson(request);
      await requireAirlockProof("to-enterprise", body.airlockRunId);
      enterpriseConfig = await enterpriseVault.readConfig();
      await persistMigrationState({ kv: "enterprise" });
      appConfig = enterpriseConfig;
      metrics.lockCutovers += 1;
    }
    return sendJson(response, 200, { migration: migrationState, app: appConfig });
  }
  if (request.method === "POST" && url.pathname === "/api/migration/retire-oss") {
    const counts = await encryptedCounts();
    const allEnterprise = [migrationState.pki, migrationState.database, migrationState.transitWrites, migrationState.kv]
      .every((value) => value === "enterprise");
    if (!allEnterprise || counts.oss_encrypted !== 0) {
      throw new Error("Every lock and ciphertext must be on Enterprise before OSS retirement");
    }
    if (!migrationState.ossRetired) {
      await persistMigrationState({ ossRetired: true, direction: "to-enterprise" });
      vault.retire();
    }
    return sendJson(response, 200, { migration: migrationState, oss: vault.status() });
  }
  if (request.method === "POST" && url.pathname === "/api/migration/reverse/reactivate-oss") {
    vault.activate();
    ossConfig = await vault.readConfig();
    if (migrationState.ossRetired || migrationState.direction !== "to-oss") {
      await persistMigrationState({ ossRetired: false, direction: "to-oss" });
    }
    return sendJson(response, 200, { migration: migrationState, oss: vault.status() });
  }
  if (request.method === "POST" && url.pathname === "/api/migration/reverse/cutover-pki") {
    if (migrationState.ossRetired) throw new Error("Reactivate OSS before moving PKI back");
    if (migrationState.pki !== "oss") {
      certificates.setVault(vault);
      await certificates.renew(server);
      await persistMigrationState({ pki: "oss", direction: "to-oss" });
      metrics.lockCutovers += 1;
    }
    return sendJson(response, 200, { migration: migrationState, pki: certificates.status() });
  }
  if (request.method === "POST" && url.pathname === "/api/migration/reverse/cutover-database") {
    requireStage("pki", "oss", "Move PKI back to OSS before the database lock");
    if (migrationState.database !== "oss") {
      await database.rotate(vault);
      await persistMigrationState({ database: "oss", direction: "to-oss" });
      metrics.lockCutovers += 1;
    }
    return sendJson(response, 200, { migration: migrationState, database: database.status() });
  }
  if (request.method === "POST" && url.pathname === "/api/migration/reverse/cutover-transit") {
    requireStage("database", "oss", "Move the database lock back to OSS before Transit writes");
    if (migrationState.transitWrites !== "oss") {
      await persistMigrationState({ transitWrites: "oss", direction: "to-oss" });
      metrics.lockCutovers += 1;
    }
    return sendJson(response, 200, { migration: migrationState, transit: { source: "vault-oss" } });
  }
  if (request.method === "POST" && url.pathname === "/api/migration/reverse/migrate-records") {
    const body = await readJson(request);
    const batchSize = Math.min(100, Math.max(1, Number(body.batchSize || 25)));
    return sendJson(response, 200, await migrateRecords({ source: "enterprise", target: "oss", batchSize }));
  }
  if (request.method === "POST" && url.pathname === "/api/migration/reverse/cutover-kv") {
    requireStage("transitWrites", "oss", "Switch Transit writes back to OSS before KV authority");
    const counts = await encryptedCounts();
    if (counts.enterprise_encrypted !== 0) throw new Error("Migrate every Enterprise ciphertext before moving KV authority");
    if (migrationState.kv !== "oss") {
      const body = await readJson(request);
      await requireAirlockProof("to-oss", body.airlockRunId);
      ossConfig = await vault.readConfig();
      await persistMigrationState({ kv: "oss", direction: "to-oss" });
      appConfig = ossConfig;
      metrics.lockCutovers += 1;
    }
    return sendJson(response, 200, { migration: migrationState, app: appConfig });
  }
  if (request.method === "POST" && url.pathname === "/api/migration/reverse/disable-enterprise-client") {
    const counts = await encryptedCounts();
    const allOss = [migrationState.pki, migrationState.database, migrationState.transitWrites, migrationState.kv]
      .every((value) => value === "oss");
    if (!allOss || counts.enterprise_encrypted !== 0) {
      throw new Error("Every lock and ciphertext must be on OSS before disabling its Enterprise client");
    }
    if (!migrationState.enterpriseClientDisabled) {
      await persistMigrationState({ enterpriseClientDisabled: true, direction: "to-oss" });
      enterpriseVault.disable();
    }
    return sendJson(response, 200, { migration: migrationState, enterprise: enterpriseVault.status() });
  }

  return sendJson(response, 404, { error: "Not found" });
}

async function handler(request, response) {
  const started = Date.now();
  metrics.requests += 1;
  try {
    await route(request, response);
    console.log(`${request.method} ${request.url} ${response.statusCode} ${Date.now() - started}ms`);
  } catch (error) {
    metrics.errors += 1;
    console.error(`${request.method} ${request.url} failed: ${error.message}`);
    const migrationRequest = request.url?.startsWith("/api/migration/") || request.url?.startsWith("/api/airlock/");
    if (!response.headersSent) {
      sendJson(response, migrationRequest ? 409 : 500, {
        error: migrationRequest ? error.message : "Request failed",
      });
    }
  }
}

async function bootstrap() {
  let lastError;
  for (let attempt = 1; attempt <= 60; attempt += 1) {
    try {
      await validateEnterprise();
      try {
        ossConfig = await vault.readConfig();
      } catch (error) {
        console.error(`Could not read OSS configuration: ${error.message}`);
      }
      migrationState = await loadMigrationState();
      if (migrationState.version < 4) {
        await persistMigrationState({});
      }
      if (migrationState.airlockRunId) {
        try {
          airlockProof = await readAirlockProof(migrationState.direction, migrationState.airlockRunId);
        } catch (error) {
          console.error(`Could not read selected AirLock proof: ${error.message}`);
        }
      }
      appConfig = migrationState.kv === "enterprise" ? enterpriseConfig : ossConfig;
      if (!appConfig) throw new Error(`Active ${migrationState.kv} KV configuration is unavailable`);
      certificates.setVault(clientForAuthority(migrationState.pki));
      database.setVault(clientForAuthority(migrationState.database));
      await certificates.renew();
      await database.start();
      if (migrationState.ossRetired) vault.retire();
      if (migrationState.enterpriseClientDisabled) enterpriseVault.disable();
      return;
    } catch (error) {
      lastError = error;
      console.error(`Bootstrap attempt ${attempt}/60 failed: ${error.message}`);
      await delay(2_000);
    }
  }
  throw lastError;
}

await bootstrap();
server = https.createServer(certificates.material, handler);
server.listen(config.port, "0.0.0.0", () => {
  console.log(`Changing the Locks backend listening securely on ${config.port}`);
});

const certificateTimer = setInterval(() => {
  certificates.renew(server).catch((error) => console.error("Certificate renewal failed:", error.message));
}, 45 * 60 * 1000);
certificateTimer.unref();

async function shutdown() {
  clearInterval(certificateTimer);
  server.close();
  await database.close();
  process.exit(0);
}
process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);
