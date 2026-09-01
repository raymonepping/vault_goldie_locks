const SCHEME = "vault-transit:";

export function createEnvelope({ cluster, namespace = "root", keyName, ciphertext }) {
  if (!cluster || !namespace || !keyName || !ciphertext) {
    throw new Error("Incomplete Transit envelope");
  }
  return `${SCHEME}//${cluster}/${namespace}/${keyName}/${encodeURIComponent(ciphertext)}`;
}

export function parseEnvelope(value) {
  if (typeof value !== "string" || !value.startsWith(`${SCHEME}//`)) {
    throw new Error("Unsupported Transit envelope");
  }

  const parsed = new URL(value);
  const parts = parsed.pathname.split("/").filter(Boolean).map(decodeURIComponent);
  if (parts.length !== 3) {
    throw new Error("Malformed Transit envelope");
  }

  const [namespace, keyName, ciphertext] = parts;
  const versionMatch = ciphertext.match(/^vault:v(\d+):/);
  if (!versionMatch) {
    throw new Error("Malformed Vault ciphertext");
  }

  return {
    provider: "vault-transit",
    cluster: parsed.hostname,
    namespace,
    keyName,
    keyVersion: Number(versionMatch[1]),
    ciphertext,
  };
}

export function envelopePrefixFor(cluster) {
  return `${SCHEME}//${cluster}/`;
}

export const envelopePrefix = envelopePrefixFor("vault-oss");
