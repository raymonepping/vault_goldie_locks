#!/bin/sh
set -eu

VAULT_ADDR="${VAULT_ADDR:-http://vault-oss:8200}"
VAULT_UNSEAL_KEY_FILE="${VAULT_UNSEAL_KEY_FILE:-/run/secrets/vault_oss_unseal_key}"
export VAULT_ADDR

if [ ! -s "${VAULT_UNSEAL_KEY_FILE}" ]; then
  echo "ERROR: Vault OSS unseal key is missing or empty." >&2
  exit 1
fi

echo "Watching Vault OSS seal status at ${VAULT_ADDR}."

while true; do
  status_json="$(vault status -format=json 2>/dev/null || true)"

  if printf '%s' "${status_json}" | grep -q '"initialized"[[:space:]]*:[[:space:]]*true' &&
     printf '%s' "${status_json}" | grep -q '"sealed"[[:space:]]*:[[:space:]]*true'; then
    echo "Vault OSS is sealed; attempting automatic unseal."
    if vault operator unseal "$(cat "${VAULT_UNSEAL_KEY_FILE}")" >/dev/null; then
      echo "Vault OSS unsealed successfully."
    else
      echo "ERROR: Vault OSS automatic unseal failed; retrying." >&2
    fi
  fi

  sleep 5
done
