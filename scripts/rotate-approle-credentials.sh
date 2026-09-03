#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SECRETS_DIR="${PROJECT_ROOT}/.secrets"
OSS_INIT_FILE="${SECRETS_DIR}/vault-oss-init.json"
REFERENCE_ROOT="${VAULT_REFERENCE_ROOT:-${PROJECT_ROOT}/../vault_reference}"
REFERENCE_INIT_FILE="${VAULT_REFERENCE_INIT_FILE:-${REFERENCE_ROOT}/vault-1/init.txt}"
OSS_ADDR="${VAULT_OSS_HOST_ADDR:-http://127.0.0.1:8220}"
ENTERPRISE_ADDR="${VAULT_ENT_HOST_ADDR:-http://127.0.0.1:8210}"
ENTERPRISE_NAMESPACE="${VAULT_ENT_NAMESPACE:-app-production}"
VAULT_S_ADDR="${VAULT_S_HOST_ADDR:-https://127.0.0.1:8190}"
LOCK_DIR="${SECRETS_DIR}/.approle-rotation.lock"

for command_name in vault jq; do
  command -v "${command_name}" >/dev/null 2>&1 || {
    echo "ERROR: Required command '${command_name}' is not installed." >&2
    exit 1
  }
done

if [ ! -s "${OSS_INIT_FILE}" ]; then
  echo "ERROR: Vault OSS initialization file is missing: ${OSS_INIT_FILE}" >&2
  exit 1
fi
if [ ! -s "${REFERENCE_INIT_FILE}" ]; then
  echo "ERROR: Vault Reference initialization file is missing: ${REFERENCE_INIT_FILE}" >&2
  exit 1
fi

mkdir -p "${SECRETS_DIR}"
chmod 700 "${SECRETS_DIR}"
if ! mkdir "${LOCK_DIR}" 2>/dev/null; then
  echo "ERROR: Another AppRole credential rotation is already running." >&2
  exit 1
fi
trap 'rmdir "${LOCK_DIR}" 2>/dev/null || true' EXIT

OSS_ROOT_TOKEN="$(jq -er '.root_token' "${OSS_INIT_FILE}")"
ENTERPRISE_ROOT_TOKEN="$(awk '/^Initial Root Token:/ {print $NF; exit}' "${REFERENCE_INIT_FILE}")"
if [ -z "${ENTERPRISE_ROOT_TOKEN}" ]; then
  echo "ERROR: Could not parse the Vault Reference root token." >&2
  exit 1
fi

rotate_credential() {
  local cluster_label="$1"
  local address="$2"
  local namespace="$3"
  local root_token="$4"
  local role_name="$5"
  local output_file="$6"
  local role_id secret_id verification_token

  role_id="$(VAULT_ADDR="${address}" VAULT_NAMESPACE="${namespace}" VAULT_TOKEN="${root_token}" \
    vault read -field=role_id "auth/approle/role/${role_name}/role-id")"
  secret_id="$(VAULT_ADDR="${address}" VAULT_NAMESPACE="${namespace}" VAULT_TOKEN="${root_token}" \
    vault write -field=secret_id -f "auth/approle/role/${role_name}/secret-id")"

  umask 077
  jq -n --arg role_id "${role_id}" --arg secret_id "${secret_id}" \
    '{role_id: $role_id, secret_id: $secret_id}' > "${output_file}"
  chmod 600 "${output_file}"

  verification_token="$(VAULT_ADDR="${address}" VAULT_NAMESPACE="${namespace}" VAULT_TOKEN="" \
    vault write -field=token auth/approle/login role_id="${role_id}" secret_id="${secret_id}")"
  VAULT_ADDR="${address}" VAULT_NAMESPACE="${namespace}" VAULT_TOKEN="${verification_token}" \
    vault token revoke -self >/dev/null

  echo "Rotated ${cluster_label}/${role_name}."
}

vault_is_ready() {
  local address="$1"
  local namespace="$2"

  VAULT_ADDR="${address}" VAULT_NAMESPACE="${namespace}" VAULT_TOKEN="" \
    vault status >/dev/null 2>&1
}

check_vault_s() {
  local status_json=""

  status_json="$(VAULT_ADDR="${VAULT_S_ADDR}" VAULT_NAMESPACE="" VAULT_TOKEN="" \
    VAULT_SKIP_VERIFY=true vault status -format=json 2>/dev/null || true)"

  if jq -e '.sealed == true' <<<"${status_json}" >/dev/null 2>&1; then
    echo "ERROR: Vault Enterprise is unavailable because vault-s is sealed." >&2
    echo "No Vault Reference changes were made." >&2
    echo "Unseal it explicitly, then run this command again:" >&2
    echo "  cd ${REFERENCE_ROOT} && ./vault-s/scripts/vault_unseal.sh" >&2
    return 1
  fi

  if ! jq -e '.sealed == false' <<<"${status_json}" >/dev/null 2>&1; then
    echo "ERROR: Vault Enterprise is unavailable and vault-s could not be verified at ${VAULT_S_ADDR}." >&2
    echo "No Vault Reference changes were made." >&2
    return 1
  fi
}

offer_haproxy_restart() {
  local answer=""
  local reference_compose_file="${REFERENCE_ROOT}/docker-compose.yml"

  echo "Vault Enterprise is unavailable at ${ENTERPRISE_ADDR}, but vault-s is unsealed."
  echo "After a Docker Desktop restart, HAProxy may retain stale Vault container addresses."

  if [ ! -t 0 ]; then
    echo "ERROR: Cannot request permission to restart HAProxy in a non-interactive session." >&2
    echo "No Vault Reference changes were made." >&2
    return 1
  fi

  read -r -p "Restart only the Vault Reference HAProxy service? [y/N] " answer
  case "${answer}" in
    y|Y|yes|YES|Yes) ;;
    *)
      echo "HAProxy was not restarted. No Vault Reference changes were made."
      return 1
      ;;
  esac

  command -v docker >/dev/null 2>&1 || {
    echo "ERROR: Required command 'docker' is not installed; HAProxy was not restarted." >&2
    return 1
  }
  if [ ! -f "${reference_compose_file}" ]; then
    echo "ERROR: Vault Reference Compose file is missing: ${reference_compose_file}" >&2
    return 1
  fi

  echo "Restarting only Vault Reference service 'haproxy'..."
  docker compose -f "${reference_compose_file}" restart --no-deps haproxy

  for _ in {1..15}; do
    if vault_is_ready "${ENTERPRISE_ADDR}" ""; then
      echo "Vault Enterprise is reachable after the HAProxy restart."
      return 0
    fi
    sleep 2
  done

  echo "ERROR: Vault Enterprise is still unavailable after restarting HAProxy." >&2
  echo "No other Vault Reference service was changed." >&2
  return 1
}

ensure_enterprise_ready() {
  if vault_is_ready "${ENTERPRISE_ADDR}" ""; then
    return 0
  fi

  check_vault_s || return 1
  offer_haproxy_restart
}

VAULT_ADDR="${OSS_ADDR}" VAULT_NAMESPACE="" vault status >/dev/null
ensure_enterprise_ready

rotate_credential oss "${OSS_ADDR}" "" "${OSS_ROOT_TOKEN}" backend-app \
  "${SECRETS_DIR}/vault-oss-approle.json"
rotate_credential oss "${OSS_ADDR}" "" "${OSS_ROOT_TOKEN}" migration-controller \
  "${SECRETS_DIR}/vault-oss-controller.json"
rotate_credential oss "${OSS_ADDR}" "" "${OSS_ROOT_TOKEN}" airlock-reader \
  "${SECRETS_DIR}/vault-oss-airlock-reader.json"
rotate_credential oss "${OSS_ADDR}" "" "${OSS_ROOT_TOKEN}" airlock-writer \
  "${SECRETS_DIR}/vault-oss-airlock-writer.json"
rotate_credential oss "${OSS_ADDR}" "" "${OSS_ROOT_TOKEN}" airlock-verifier \
  "${SECRETS_DIR}/vault-oss-airlock-verifier.json"
rotate_credential oss "${OSS_ADDR}" "" "${OSS_ROOT_TOKEN}" airlock-attestor \
  "${SECRETS_DIR}/vault-oss-airlock-attestor.json"

rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" \
  "${ENTERPRISE_ROOT_TOKEN}" backend-app "${SECRETS_DIR}/vault-ent-approle.json"
rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" \
  "${ENTERPRISE_ROOT_TOKEN}" migration-controller "${SECRETS_DIR}/vault-ent-controller.json"
rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" \
  "${ENTERPRISE_ROOT_TOKEN}" airlock-reader "${SECRETS_DIR}/vault-ent-airlock-reader.json"
rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" \
  "${ENTERPRISE_ROOT_TOKEN}" airlock-writer "${SECRETS_DIR}/vault-ent-airlock-writer.json"
rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" \
  "${ENTERPRISE_ROOT_TOKEN}" airlock-verifier "${SECRETS_DIR}/vault-ent-airlock-verifier.json"
rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" \
  "${ENTERPRISE_ROOT_TOKEN}" airlock-attestor "${SECRETS_DIR}/vault-ent-airlock-attestor.json"

date -u +%Y-%m-%dT%H:%M:%SZ > "${SECRETS_DIR}/approle-rotation.timestamp"
chmod 600 "${SECRETS_DIR}/approle-rotation.timestamp"
unset OSS_ROOT_TOKEN ENTERPRISE_ROOT_TOKEN

echo "PASS: All Goldie Locks AppRole credentials were rotated and verified."
