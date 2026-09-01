#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
COMPOSE_FILE="${PROJECT_ROOT}/docker-compose.yml"
INIT_FILE="${PROJECT_ROOT}/.secrets/vault-oss-init.json"

if [ ! -s "${INIT_FILE}" ]; then
  echo "ERROR: Vault initialization file is missing. Run scripts/start-vault-oss.sh." >&2
  exit 1
fi

ROOT_TOKEN="$(jq -er '.root_token' "${INIT_FILE}")"

vault_cmd() {
  docker compose -f "${COMPOSE_FILE}" exec -T \
    -e VAULT_TOKEN="${ROOT_TOKEN}" vault-oss vault "$@"
}

STATUS="$(vault_cmd status -format=json)"
test "$(jq -r '.initialized' <<<"${STATUS}")" = "true"
test "$(jq -r '.sealed' <<<"${STATUS}")" = "false"

for path in secret transit pki database; do
  vault_cmd secrets list -format=json | jq -e --arg path "${path}/" 'has($path)' >/dev/null
done
vault_cmd auth list -format=json | jq -e 'has("approle/")' >/dev/null
vault_cmd read transit/keys/customer-data >/dev/null
vault_cmd read database/config/postgresql >/dev/null
vault_cmd read auth/approle/role/backend-app >/dev/null

curl -fsS "http://127.0.0.1:8220/v1/sys/health" | \
  jq -e '.initialized == true and .sealed == false' >/dev/null

echo "PASS: Vault OSS is initialized, unsealed, reachable on localhost:8220, and provisioned."
