import test from "node:test";
import assert from "node:assert/strict";
import { createEnvelope, parseEnvelope } from "../src/envelope.js";

test("Transit envelope round-trips cluster and key metadata", () => {
  const envelope = createEnvelope({
    cluster: "vault-oss",
    namespace: "root",
    keyName: "customer-data",
    ciphertext: "vault:v1:opaque-value",
  });
  assert.deepEqual(parseEnvelope(envelope), {
    provider: "vault-transit",
    cluster: "vault-oss",
    namespace: "root",
    keyName: "customer-data",
    keyVersion: 1,
    ciphertext: "vault:v1:opaque-value",
  });
});

test("Transit envelope rejects a bare Vault ciphertext", () => {
  assert.throws(() => parseEnvelope("vault:v1:opaque-value"), /Unsupported/);
});

test("Enterprise envelope preserves namespace routing", () => {
  const envelope = createEnvelope({
    cluster: "vault-ent",
    namespace: "app-production",
    keyName: "customer-data",
    ciphertext: "vault:v2:enterprise-value",
  });
  const parsed = parseEnvelope(envelope);
  assert.equal(parsed.cluster, "vault-ent");
  assert.equal(parsed.namespace, "app-production");
  assert.equal(parsed.keyVersion, 2);
});
