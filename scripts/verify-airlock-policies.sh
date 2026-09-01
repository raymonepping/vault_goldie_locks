#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SECRETS_DIR="${PROJECT_ROOT}/.secrets"
OSS_ADDR="${VAULT_OSS_ADDR:-http://127.0.0.1:8220}"
ENT_ADDR="${VAULT_ENT_ADDR:-http://127.0.0.1:8210}"
ENT_NAMESPACE="${VAULT_ENT_NAMESPACE:-app-production}"
PROBE_RUN_ID="00000000-0000-4000-8000-000000000000"

login() {
  local address="$1" namespace="$2" credential_file="$3"
  local role_id secret_id
  role_id="$(jq -er '.role_id' "${credential_file}")"
  secret_id="$(jq -er '.secret_id' "${credential_file}")"
  local headers=(-H 'content-type: application/json')
  [ -z "${namespace}" ] || headers+=(-H "x-vault-namespace: ${namespace}")
  curl -fsS -X POST "${address}/v1/auth/approle/login" "${headers[@]}" \
    --data "$(jq -cn --arg role_id "${role_id}" --arg secret_id "${secret_id}" '{role_id:$role_id,secret_id:$secret_id}')" | \
    jq -er '.auth.client_token'
}

capabilities() {
  local address="$1" namespace="$2" token="$3"
  local headers=(-H 'content-type: application/json' -H "x-vault-token: ${token}")
  [ -z "${namespace}" ] || headers+=(-H "x-vault-namespace: ${namespace}")
  curl -fsS -X POST "${address}/v1/sys/capabilities-self" "${headers[@]}" \
    --data "$(jq -cn --arg proof "secret/data/changing-locks/airlock-proof/${PROBE_RUN_ID}" \
      '{paths:["secret/data/changing-locks/migration","secret/data/changing-locks/static/customer-api",$proof]}')"
}

revoke() {
  local address="$1" namespace="$2" token="$3"
  local headers=(-H "x-vault-token: ${token}")
  [ -z "${namespace}" ] || headers+=(-H "x-vault-namespace: ${namespace}")
  curl -fsS -X POST "${address}/v1/auth/token/revoke-self" "${headers[@]}" >/dev/null
}

verify_cluster() {
  local label="$1" address="$2" namespace="$3" prefix="$4"
  echo "Verifying ${label} application/control-plane policy separation..."

  local token caps proof_path
  proof_path="secret/data/changing-locks/airlock-proof/${PROBE_RUN_ID}"

  token="$(login "${address}" "${namespace}" "${SECRETS_DIR}/${prefix}-approle.json")"
  caps="$(capabilities "${address}" "${namespace}" "${token}")"
  jq -e --arg proof "${proof_path}" '
    .data["secret/data/changing-locks/migration"] == ["deny"] and
    .data["secret/data/changing-locks/static/customer-api"] == ["deny"] and
    .data[$proof] == ["deny"]
  ' <<<"${caps}" >/dev/null
  revoke "${address}" "${namespace}" "${token}"

  token="$(login "${address}" "${namespace}" "${SECRETS_DIR}/${prefix}-controller.json")"
  caps="$(capabilities "${address}" "${namespace}" "${token}")"
  jq -e --arg proof "${proof_path}" '
    (.data["secret/data/changing-locks/migration"] | sort) == ["create","read","update"] and
    .data["secret/data/changing-locks/static/customer-api"] == ["deny"] and
    .data[$proof] == ["read"]
  ' <<<"${caps}" >/dev/null
  revoke "${address}" "${namespace}" "${token}"

  token="$(login "${address}" "${namespace}" "${SECRETS_DIR}/${prefix}-airlock-attestor.json")"
  caps="$(capabilities "${address}" "${namespace}" "${token}")"
  jq -e --arg proof "${proof_path}" '
    .data["secret/data/changing-locks/migration"] == ["deny"] and
    .data["secret/data/changing-locks/static/customer-api"] == ["deny"] and
    .data[$proof] == ["create"]
  ' <<<"${caps}" >/dev/null
  revoke "${address}" "${namespace}" "${token}"
}

verify_cluster "Vault OSS" "${OSS_ADDR}" "" "vault-oss"
verify_cluster "Vault Enterprise app-production/" "${ENT_ADDR}" "${ENT_NAMESPACE}" "vault-ent"

echo "PASS: Application tokens cannot write control state or evidence; controllers and create-only attestors are isolated."
