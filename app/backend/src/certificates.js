import { X509Certificate } from "node:crypto";

export class CertificateManager {
  constructor({ vault, metrics }) {
    this.vault = vault;
    this.metrics = metrics;
    this.material = null;
    this.details = null;
    this.generation = 0;
    this.renewalPromise = null;
  }

  setVault(vault) {
    this.vault = vault;
  }

  async renew(server) {
    if (this.renewalPromise) return this.renewalPromise;
    this.renewalPromise = this.#renew(server);
    try {
      return await this.renewalPromise;
    } finally {
      this.renewalPromise = null;
    }
  }

  async #renew(server) {
    const issued = await this.vault.issueCertificate();
    const certificate = new X509Certificate(issued.certificate);
    this.material = {
      key: issued.private_key,
      cert: issued.certificate,
      ca: issued.issuing_ca,
    };
    this.generation += 1;
    this.details = {
      source: this.vault.label,
      namespace: this.vault.namespace || "root",
      subject: certificate.subject,
      issuer: certificate.issuer,
      validFrom: certificate.validFrom,
      validTo: certificate.validTo,
      fingerprint256: certificate.fingerprint256,
      serialNumber: certificate.serialNumber,
      generation: this.generation,
      reloadedAt: new Date().toISOString(),
    };
    if (server) server.setSecureContext(this.material);
    this.metrics.certificateReloads += 1;
    return this.details;
  }

  status() {
    return this.details;
  }
}
