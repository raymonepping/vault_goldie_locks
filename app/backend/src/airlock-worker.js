import process from "node:process";
import { Airlock } from "./airlock.js";
import { VaultClient } from "./vault.js";

function client(address, file, namespace, label) {
  if (!address || !file) throw new Error(`AirLock credential is not configured for ${label}`);
  return new VaultClient({ address, approleFile: file, namespace, label });
}

const ossAddress = process.env.VAULT_ADDR || "https://vault-oss:8200";
const enterpriseAddress = process.env.VAULT_ENT_ADDR;
const enterpriseNamespace = process.env.VAULT_ENT_NAMESPACE || "app-production";
const attestors = {
  oss: client(ossAddress, process.env.VAULT_OSS_AIRLOCK_ATTESTOR_FILE, null, "airlock-oss-attestor"),
  enterprise: client(enterpriseAddress, process.env.VAULT_ENT_AIRLOCK_ATTESTOR_FILE, enterpriseNamespace, "airlock-ent-attestor"),
};
const airlock = new Airlock({
  clients: {
    oss: {
      reader: client(ossAddress, process.env.VAULT_OSS_AIRLOCK_READER_FILE, null, "airlock-oss-reader"),
      writer: client(ossAddress, process.env.VAULT_OSS_AIRLOCK_WRITER_FILE, null, "airlock-oss-writer"),
      verifier: client(ossAddress, process.env.VAULT_OSS_AIRLOCK_VERIFIER_FILE, null, "airlock-oss-verifier"),
    },
    enterprise: {
      reader: client(enterpriseAddress, process.env.VAULT_ENT_AIRLOCK_READER_FILE, enterpriseNamespace, "airlock-ent-reader"),
      writer: client(enterpriseAddress, process.env.VAULT_ENT_AIRLOCK_WRITER_FILE, enterpriseNamespace, "airlock-ent-writer"),
      verifier: client(enterpriseAddress, process.env.VAULT_ENT_AIRLOCK_VERIFIER_FILE, enterpriseNamespace, "airlock-ent-verifier"),
    },
  },
  onComplete: async (result) => {
    const proof = { artifactVersion: 1, ...result };
    for (const attestor of Object.values(attestors)) attestor.activate();
    try {
      await Promise.all(Object.values(attestors).map((attestor) => attestor.writeAirlockProof(result.runId, proof)));
      result.proofStored = true;
    } finally {
      await Promise.allSettled(Object.values(attestors).map((attestor) => attestor.revokeSelf()));
    }
  },
});

process.once("message", async (message) => {
  try {
    let result;
    if (message.action === "inventory") result = await airlock.inventory(message.payload.direction);
    else if (message.action === "push") result = await airlock.push(message.payload);
    else if (message.action === "verify-proof") {
      result = await airlock.verifyProofFresh(message.payload.direction, message.payload.inventory);
    } else throw new Error("Unknown AirLock worker action");
    process.send({ ok: true, result }, () => process.exit(0));
  } catch (error) {
    process.send({ ok: false, error: error.message }, () => process.exit(1));
  }
});
