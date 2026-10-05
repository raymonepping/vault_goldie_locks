import pg from "pg";
import { createHash } from "node:crypto";

const { Pool } = pg;

function displayIdentity(username, source) {
  if (!username) return null;
  const fingerprint = createHash("sha256").update(username).digest("hex").slice(0, 8);
  return `${source === "vault-ent" ? "v-ent" : "v-oss"}-backend-… · ${fingerprint}`;
}

export class DatabaseManager {
  constructor({ vault, host, database, metrics }) {
    this.vault = vault;
    this.host = host;
    this.database = database;
    this.metrics = metrics;
    this.active = null;
    this.rotationPromise = null;
    this.rotationTimer = null;
    this.previousIdentity = null;
    this.lastRotationAt = null;
    this.lastRevocationAt = null;
  }

  async start() {
    await this.rotate();
  }

  setVault(vault) {
    this.vault = vault;
  }

  async rotate(vault = this.vault) {
    if (this.rotationPromise) return this.rotationPromise;
    this.rotationPromise = this.#rotate(vault);
    try {
      return await this.rotationPromise;
    } finally {
      this.rotationPromise = null;
    }
  }

  async #rotate(vault) {
    const credentials = await vault.getDatabaseCredentials();
    const newPool = new Pool({
      host: this.host,
      port: 5432,
      database: this.database,
      user: credentials.username,
      password: credentials.password,
      max: 10,
      connectionTimeoutMillis: 5_000,
      idleTimeoutMillis: 30_000,
    });
    // An idle client can die under the pool: Vault revoking this lease ends
    // the role's sessions. Without a listener the 'error' event kills the
    // process; with one, the pool drops the client and the next query's
    // "role does not exist" rotates to a fresh credential (query() below).
    newPool.on("error", (error) => {
      console.error(`Idle database connection lost (${credentials.username}): ${error.message}`);
    });

    try {
      await newPool.query("SELECT current_user, count(*) FROM demo_items");
    } catch (error) {
      await newPool.end();
      await vault.revokeLease(credentials.leaseId).catch(() => {});
      throw error;
    }

    const previous = this.active;
    this.active = {
      pool: newPool,
      username: credentials.username,
      leaseId: credentials.leaseId,
      leaseExpiresAt: Date.now() + credentials.leaseDuration * 1000,
      vault,
    };
    this.vault = vault;
    this.lastRotationAt = new Date().toISOString();
    this.metrics.databaseRotations += 1;

    const rotateIn = Math.max(60_000, credentials.leaseDuration * 1000 - 300_000);
    this.#scheduleRotation(rotateIn);

    if (previous) {
      this.previousIdentity = displayIdentity(previous.username, previous.vault.label);
      await previous.pool.end();
      await previous.vault.revokeLease(previous.leaseId).catch((error) => {
        console.error("Previous database lease was already unavailable:", error.message);
      });
      this.lastRevocationAt = new Date().toISOString();
      this.metrics.databaseRevocations += 1;
    }
  }

  #scheduleRotation(delay) {
    clearTimeout(this.rotationTimer);
    this.rotationTimer = setTimeout(() => {
      this.rotate().catch((error) => {
        console.error("Scheduled database rotation failed:", error.message);
        this.#scheduleRotation(30_000);
      });
    }, delay);
    this.rotationTimer.unref();
  }

  async query(text, values = [], retry = true) {
    if (!this.active) throw new Error("Database pool is not ready");
    try {
      return await this.active.pool.query(text, values);
    } catch (error) {
      const invalidCredential = /password authentication failed|role .* does not exist/i.test(error.message);
      if (!retry || !invalidCredential) throw error;
      console.error("Active database credential was invalid; rotating the pool and retrying once.");
      await this.rotate();
      return this.query(text, values, false);
    }
  }

  status() {
    return {
      ready: Boolean(this.active),
      activeIdentity: displayIdentity(this.active?.username, this.active?.vault.label),
      source: this.active?.vault.label || null,
      previousRevokedIdentity: this.previousIdentity,
      leaseExpiresAt: this.active ? new Date(this.active.leaseExpiresAt).toISOString() : null,
      lastRotationAt: this.lastRotationAt,
      lastRevocationAt: this.lastRevocationAt,
    };
  }

  async close() {
    clearTimeout(this.rotationTimer);
    if (this.active) await this.active.pool.end();
  }
}
