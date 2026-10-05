import { readFile, stat } from "node:fs/promises";
import { join } from "node:path";

export class VaultRequestError extends Error {
  constructor(message, { status, method, path } = {}) {
    super(message);
    this.name = "VaultRequestError";
    this.status = status;
    this.method = method;
    this.path = path;
  }
}

export class VaultClient {
  constructor({ address, approleFile, namespace = null, label = "vault" }) {
    this.address = address.replace(/\/$/, "");
    this.approleFile = approleFile;
    this.namespace = namespace;
    this.label = label;
    this.token = null;
    this.tokenExpiresAt = 0;
    this.loginPromise = null;
    this.authenticatedAt = null;
    this.disabled = false;
  }

  async login() {
    if (this.loginPromise) return this.loginPromise;
    this.loginPromise = this.#login();
    try {
      return await this.loginPromise;
    } finally {
      this.loginPromise = null;
    }
  }

  // Read at every login, never cached: the rotator replaces the secret-id on
  // Vault's own schedule and destroys the one it replaced. A directory holds
  // role-id and secret-id files (written atomically by the rotator); a file is
  // the JSON {role_id, secret_id} form the tests use.
  async #readCredentials() {
    if ((await stat(this.approleFile)).isDirectory()) {
      const [roleId, secretId] = await Promise.all([
        readFile(join(this.approleFile, "role-id"), "utf8"),
        readFile(join(this.approleFile, "secret-id"), "utf8"),
      ]);
      return { role_id: roleId.trim(), secret_id: secretId.trim() };
    }
    return JSON.parse(await readFile(this.approleFile, "utf8"));
  }

  async #login() {
    const credentials = await this.#readCredentials();
    const response = await fetch(`${this.address}/v1/auth/approle/login`, {
      method: "POST",
      headers: this.#headers(),
      body: JSON.stringify({ role_id: credentials.role_id, secret_id: credentials.secret_id }),
    });
    const payload = await response.json();
    if (!response.ok || !payload.auth?.client_token) {
      throw new Error(`${this.label} AppRole login failed (${response.status})`);
    }
    this.token = payload.auth.client_token;
    this.tokenExpiresAt = Date.now() + payload.auth.lease_duration * 1000;
    this.authenticatedAt = new Date().toISOString();
  }

  async ensureToken() {
    if (this.disabled) throw new Error(`${this.label} client is retired`);
    if (!this.token || Date.now() > this.tokenExpiresAt - 60_000) {
      await this.login();
    }
  }

  async request(method, path, body, retry = true) {
    await this.ensureToken();
    const response = await fetch(`${this.address}/v1/${path}`, {
      method,
      headers: this.#headers(this.token),
      body: body === undefined ? undefined : JSON.stringify(body),
    });

    if (response.status === 403 && retry) {
      this.token = null;
      return this.request(method, path, body, false);
    }

    const text = await response.text();
    const payload = text ? JSON.parse(text) : {};
    if (!response.ok) {
      throw new VaultRequestError(`Vault request failed for ${method} ${path} (${response.status})`, {
        status: response.status,
        method,
        path,
      });
    }
    return payload;
  }

  #headers(token = null) {
    const headers = { "content-type": "application/json" };
    if (token) headers["x-vault-token"] = token;
    if (this.namespace) headers["x-vault-namespace"] = this.namespace;
    return headers;
  }

  async readConfig() {
    const payload = await this.request("GET", "secret/data/changing-locks/config");
    const { demo_service_token: _redacted, ...safeConfig } = payload.data.data;
    return safeConfig;
  }

  async readMigrationState() {
    const payload = await this.request("GET", "secret/data/changing-locks/migration");
    return payload.data.data;
  }

  async writeMigrationState(state) {
    await this.request("POST", "secret/data/changing-locks/migration", { data: state });
  }

  async listKv(prefix) {
    const payload = await this.request("LIST", `secret/metadata/${prefix}`);
    return { keys: payload.data.keys || [], requestId: payload.request_id || null };
  }

  async readKvMetadata(path) {
    const payload = await this.request("GET", `secret/metadata/${path}`);
    return { metadata: payload.data, requestId: payload.request_id || null };
  }

  async readKvVersion(path, version = null) {
    const suffix = version === null ? "" : `?version=${encodeURIComponent(version)}`;
    const payload = await this.request("GET", `secret/data/${path}${suffix}`);
    return {
      data: payload.data.data,
      metadata: payload.data.metadata,
      requestId: payload.request_id || null,
    };
  }

  async writeKvVersion(path, data, cas = null) {
    const body = { data };
    if (cas !== null) body.options = { cas };
    const payload = await this.request("POST", `secret/data/${path}`, body);
    return { version: payload.data.version, requestId: payload.request_id || null };
  }

  async writeKvMetadata(path, metadata = {}) {
    const payload = await this.request("POST", `secret/metadata/${path}`, metadata);
    return { requestId: payload.request_id || null };
  }

  async writeAirlockProof(runId, proof) {
    return this.writeKvVersion(`changing-locks/airlock-proof/${runId}`, proof, 0);
  }

  async readAirlockProof(runId) {
    const payload = await this.readKvVersion(`changing-locks/airlock-proof/${runId}`);
    return payload.data;
  }

  async encrypt(value) {
    const plaintext = Buffer.from(value, "utf8").toString("base64");
    const payload = await this.request("POST", "transit/encrypt/customer-data", { plaintext });
    return payload.data.ciphertext;
  }

  async decrypt(ciphertext) {
    const payload = await this.request("POST", "transit/decrypt/customer-data", { ciphertext });
    return Buffer.from(payload.data.plaintext, "base64").toString("utf8");
  }

  async issueCertificate() {
    const payload = await this.request("POST", "pki/issue/backend-app", {
      common_name: "backend.local",
      ttl: "1h",
    });
    return payload.data;
  }

  async getDatabaseCredentials() {
    const payload = await this.request("GET", "database/creds/backend-app");
    return {
      username: payload.data.username,
      password: payload.data.password,
      leaseId: payload.lease_id,
      leaseDuration: payload.lease_duration,
    };
  }

  async revokeLease(leaseId) {
    await this.request("PUT", "sys/leases/revoke", { lease_id: leaseId });
  }

  status() {
    return {
      label: this.label,
      address: this.address,
      namespace: this.namespace || "root",
      authenticated: Boolean(this.token),
      disabled: this.disabled,
      authenticatedAt: this.authenticatedAt,
      tokenExpiresAt: this.tokenExpiresAt ? new Date(this.tokenExpiresAt).toISOString() : null,
    };
  }

  retire() {
    this.disable();
  }

  disable() {
    this.token = null;
    this.tokenExpiresAt = 0;
    this.disabled = true;
  }

  activate() {
    this.disabled = false;
  }

  async revokeSelf() {
    if (!this.token) return;
    const token = this.token;
    this.token = null;
    this.tokenExpiresAt = 0;
    try {
      await fetch(`${this.address}/v1/auth/token/revoke-self`, {
        method: "POST",
        headers: this.#headers(token),
      });
    } finally {
      this.disabled = true;
    }
  }
}
