import { fork } from "node:child_process";

export class AirlockRunner {
  constructor({ onComplete = null, timeoutMs = 120_000 } = {}) {
    this.onComplete = onComplete;
    this.timeoutMs = timeoutMs;
    this.running = false;
    this.lastRun = null;
  }

  async #execute(action, payload) {
    if (this.running) throw new Error("An AirLock operation is already running");
    this.running = true;
    const child = fork(new URL("./airlock-worker.js", import.meta.url), [], {
      env: process.env,
      stdio: ["ignore", "ignore", "ignore", "ipc"],
    });
    try {
      return await new Promise((resolve, reject) => {
        let received = false;
        const timer = setTimeout(() => {
          child.kill("SIGKILL");
          reject(new Error("AirLock worker timed out"));
        }, this.timeoutMs);
        child.once("message", (message) => {
          received = true;
          clearTimeout(timer);
          if (message.ok) resolve(message.result);
          else reject(new Error(message.error || "AirLock worker failed"));
        });
        child.once("error", (error) => {
          clearTimeout(timer);
          reject(error);
        });
        child.once("exit", (code) => {
          if (!received) {
            clearTimeout(timer);
            reject(new Error(`AirLock worker exited before returning evidence (${code})`));
          }
        });
        child.send({ action, payload });
      });
    } finally {
      this.running = false;
    }
  }

  inventory(direction) {
    return this.#execute("inventory", { direction });
  }

  async push(payload) {
    const result = await this.#execute("push", payload);
    this.lastRun = result;
    if (this.onComplete) await this.onComplete(result);
    return result;
  }

  verifyProofFresh(direction, inventory) {
    return this.#execute("verify-proof", { direction, inventory });
  }

  status() {
    return { running: this.running, prefix: "changing-locks/static", lastRun: this.lastRun };
  }
}
