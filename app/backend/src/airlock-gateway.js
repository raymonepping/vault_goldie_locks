import { readFile } from "node:fs/promises";

export class AirlockGateway {
  constructor({ address, controlTokenFile }) {
    this.address = address.replace(/\/$/, "");
    this.controlTokenFile = controlTokenFile;
    this.lastRun = null;
    this.running = false;
  }

  async #request(method, path, payload) {
    const token = (await readFile(this.controlTokenFile, "utf8")).trim();
    const response = await fetch(`${this.address}${path}`, {
      method,
      headers: { "content-type": "application/json", "x-airlock-control-token": token },
      body: payload === undefined ? undefined : JSON.stringify(payload),
    });
    const result = await response.json();
    if (!response.ok) throw new Error(result.error || `AirLock service failed (${response.status})`);
    return result;
  }

  inventory(direction) {
    return this.#request("GET", `/inventory?direction=${encodeURIComponent(direction)}`);
  }

  async push(payload) {
    this.running = true;
    try {
      const result = await this.#request("POST", "/push", payload);
      this.lastRun = result;
      return result;
    } finally {
      this.running = false;
    }
  }

  async verifyProofFresh(direction, inventory) {
    const result = await this.#request("POST", "/verify-proof", { direction, inventory });
    return result.fresh;
  }

  status() {
    return { running: this.running, prefix: "changing-locks/static", lastRun: this.lastRun };
  }
}
