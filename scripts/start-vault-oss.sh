#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SECRETS_DIR="${PROJECT_ROOT}/.secrets"
POSTGRES_PASSWORD_FILE="${SECRETS_DIR}/postgres-admin-password"
AIRLOCK_CONTROL_TOKEN_FILE="${SECRETS_DIR}/airlock-control-token"

mkdir -p "${SECRETS_DIR}"
chmod 700 "${SECRETS_DIR}"

if [ ! -s "${POSTGRES_PASSWORD_FILE}" ]; then
  umask 077
  openssl rand -hex 32 > "${POSTGRES_PASSWORD_FILE}"
fi
chmod 600 "${POSTGRES_PASSWORD_FILE}"

if [ ! -s "${AIRLOCK_CONTROL_TOKEN_FILE}" ]; then
  umask 077
  openssl rand -hex 32 > "${AIRLOCK_CONTROL_TOKEN_FILE}"
fi
chmod 600 "${AIRLOCK_CONTROL_TOKEN_FILE}"

docker compose -f "${PROJECT_ROOT}/docker-compose.yml" up -d postgres vault-oss
"${SCRIPT_DIR}/init-vault-oss.sh"
"${SCRIPT_DIR}/provision-enterprise-target.sh"
docker compose -f "${PROJECT_ROOT}/docker-compose.yml" up -d --build \
  vault-oss-unseal vault-approle-rotator airlock backend frontend

echo "Application UI: http://127.0.0.1:8240"
