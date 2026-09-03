#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
COMPOSE_FILE="${PROJECT_ROOT}/docker-compose.yml"
SECRETS_DIR="${PROJECT_ROOT}/.secrets"
OSS_INIT_FILE="${SECRETS_DIR}/vault-oss-init.json"
OSS_UNSEAL_KEY_FILE="${SECRETS_DIR}/vault-oss-unseal-key"
ROTATOR_FILE="${SECRETS_DIR}/vault-oss-rotator.json"
APPROLE_FILE="${SECRETS_DIR}/vault-oss-approle.json"
CONTROLLER_FILE="${SECRETS_DIR}/vault-oss-controller.json"
AIRLOCK_READER_FILE="${SECRETS_DIR}/vault-oss-airlock-reader.json"
AIRLOCK_WRITER_FILE="${SECRETS_DIR}/vault-oss-airlock-writer.json"
AIRLOCK_VERIFIER_FILE="${SECRETS_DIR}/vault-oss-airlock-verifier.json"
AIRLOCK_ATTESTOR_FILE="${SECRETS_DIR}/vault-oss-airlock-attestor.json"
OSS_CA_FILE="${SECRETS_DIR}/vault-oss-ca.pem"
POSTGRES_PASSWORD_FILE="${SECRETS_DIR}/postgres-admin-password"

export VAULT_ADDR="http://127.0.0.1:8220"

mkdir -p "${SECRETS_DIR}"
chmod 700 "${SECRETS_DIR}"

if [ ! -s "${POSTGRES_PASSWORD_FILE}" ]; then
  echo "ERROR: ${POSTGRES_PASSWORD_FILE} is missing. Run scripts/start-vault-oss.sh." >&2
  exit 1
fi

echo "Waiting for Vault OSS and PostgreSQL..."
for attempt in $(seq 1 30); do
  if docker compose -f "${COMPOSE_FILE}" exec -T vault-oss vault status >/dev/null 2>&1; then
    break
  else
    status=$?
  fi
  # vault status returns 2 when the server is reachable but sealed.
  if [ "${status}" -eq 2 ]; then
    break
  fi
  if [ "${attempt}" -eq 30 ]; then
    echo "ERROR: Vault OSS did not become ready." >&2
    docker compose -f "${COMPOSE_FILE}" logs vault-oss
    exit 1
  fi
  sleep 1
done

STATUS_JSON="$(docker compose -f "${COMPOSE_FILE}" exec -T vault-oss vault status -format=json 2>/dev/null || true)"
if [ "$(jq -r '.initialized' <<<"${STATUS_JSON}")" != "true" ]; then
  echo "Initializing Vault OSS..."
  umask 077
  docker compose -f "${COMPOSE_FILE}" exec -T vault-oss \
    vault operator init -key-shares=1 -key-threshold=1 -format=json > "${OSS_INIT_FILE}"
  chmod 600 "${OSS_INIT_FILE}"
elif [ ! -s "${OSS_INIT_FILE}" ]; then
  echo "ERROR: Vault is initialized but ${OSS_INIT_FILE} is missing." >&2
  echo "The existing data cannot be unsealed without its original key." >&2
  exit 1
fi

UNSEAL_KEY="$(jq -er '.unseal_keys_b64[0]' "${OSS_INIT_FILE}")"
ROOT_TOKEN="$(jq -er '.root_token' "${OSS_INIT_FILE}")"
umask 077
printf '%s\n' "${UNSEAL_KEY}" > "${OSS_UNSEAL_KEY_FILE}"
chmod 600 "${OSS_UNSEAL_KEY_FILE}"
STATUS_JSON="$(docker compose -f "${COMPOSE_FILE}" exec -T vault-oss vault status -format=json 2>/dev/null || true)"

if [ "$(jq -r '.sealed' <<<"${STATUS_JSON}")" = "true" ]; then
  echo "Unsealing Vault OSS..."
  docker compose -f "${COMPOSE_FILE}" exec -T vault-oss \
    vault operator unseal "${UNSEAL_KEY}" >/dev/null
fi

vault_cmd() {
  docker compose -f "${COMPOSE_FILE}" exec -T \
    -e VAULT_TOKEN="${ROOT_TOKEN}" vault-oss vault "$@"
}

secret_mount_exists() {
  vault_cmd secrets list -format=json | jq -e --arg path "$1/" 'has($path)' >/dev/null
}

auth_mount_exists() {
  vault_cmd auth list -format=json | jq -e --arg path "$1/" 'has($path)' >/dev/null
}

echo "Provisioning Vault OSS engines..."
secret_mount_exists secret || vault_cmd secrets enable -path=secret -version=2 kv >/dev/null
secret_mount_exists transit || vault_cmd secrets enable transit >/dev/null
secret_mount_exists pki || vault_cmd secrets enable pki >/dev/null
secret_mount_exists database || vault_cmd secrets enable database >/dev/null
auth_mount_exists approle || vault_cmd auth enable approle >/dev/null

if ! vault_cmd audit list -format=json | jq -e 'has("file/")' >/dev/null; then
  vault_cmd audit enable file file_path=/vault/logs/audit.log >/dev/null
fi

DEMO_SERVICE_TOKEN="$(openssl rand -hex 24)"
vault_cmd kv put secret/changing-locks/config \
  app_name=changing-locks \
  environment=oss-baseline \
  active_vault=oss \
  transit_key=customer-data \
  demo_service_token="${DEMO_SERVICE_TOKEN}" >/dev/null

if ! vault_cmd kv get secret/changing-locks/static/customer-api >/dev/null 2>&1; then
  vault_cmd kv put secret/changing-locks/static/customer-api \
    api_key="$(openssl rand -hex 18)" endpoint=https://api.example.internal/v1 rotation=initial >/dev/null
  vault_cmd kv put secret/changing-locks/static/customer-api \
    api_key="$(openssl rand -hex 18)" endpoint=https://api.example.internal/v2 rotation=scheduled >/dev/null
  vault_cmd kv put secret/changing-locks/static/customer-api \
    api_key="$(openssl rand -hex 18)" endpoint=https://api.example.internal/v3 rotation=current >/dev/null
fi

if ! vault_cmd kv get secret/changing-locks/migration >/dev/null 2>&1; then
  vault_cmd kv put secret/changing-locks/migration \
    version=4 \
    pki=oss \
    database=oss \
    transit_writes=oss \
    kv=oss \
    oss_retired=false \
    enterprise_client_disabled=false \
    direction=to-enterprise \
    updated_at=1970-01-01T00:00:00Z >/dev/null
fi

if ! vault_cmd read transit/keys/customer-data >/dev/null 2>&1; then
  vault_cmd write -f transit/keys/customer-data \
    type=aes256-gcm96 exportable=false allow_plaintext_backup=false >/dev/null
fi

vault_cmd secrets tune -max-lease-ttl=87600h pki >/dev/null
if ! vault_cmd list -format=json pki/issuers 2>/dev/null | jq -e 'length > 0' >/dev/null; then
  vault_cmd write -format=json pki/root/generate/internal \
    common_name="Changing the Locks OSS Root CA" \
    issuer_name=oss-root-ca \
    ttl=87600h >/dev/null
fi
vault_cmd write pki/roles/backend-app \
  allowed_domains=backend.local \
  allow_subdomains=true \
  allow_bare_domains=true \
  max_ttl=72h >/dev/null
vault_cmd read -field=certificate pki/cert/ca > "${OSS_CA_FILE}"
chmod 644 "${OSS_CA_FILE}"

POSTGRES_PASSWORD="$(tr -d '\r\n' < "${POSTGRES_PASSWORD_FILE}")"
vault_cmd write database/config/postgresql \
  plugin_name=postgresql-database-plugin \
  allowed_roles=backend-app \
  connection_url='postgresql://{{username}}:{{password}}@postgres:5432/changing_locks?sslmode=disable' \
  username=vaultadmin \
  password="${POSTGRES_PASSWORD}" >/dev/null

CREATION_STATEMENTS="CREATE ROLE \"{{name}}\" WITH LOGIN PASSWORD '{{password}}' VALID UNTIL '{{expiration}}'; GRANT CONNECT ON DATABASE changing_locks TO \"{{name}}\"; GRANT USAGE ON SCHEMA public TO \"{{name}}\"; GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO \"{{name}}\"; GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO \"{{name}}\";"
vault_cmd write database/roles/backend-app \
  db_name=postgresql \
  creation_statements="${CREATION_STATEMENTS}" \
  default_ttl=1h \
  max_ttl=4h >/dev/null

vault_cmd policy write changing-locks-app - <<'POLICY'
path "secret/data/changing-locks/config" {
  capabilities = ["read"]
}

path "transit/encrypt/customer-data" {
  capabilities = ["update"]
}

path "transit/decrypt/customer-data" {
  capabilities = ["update"]
}

path "database/creds/backend-app" {
  capabilities = ["read"]
}

path "pki/issue/backend-app" {
  capabilities = ["create", "update"]
}

path "sys/leases/revoke" {
  capabilities = ["update"]
}
POLICY

vault_cmd policy write changing-locks-controller - <<'POLICY'
path "secret/data/changing-locks/migration" {
  capabilities = ["create", "read", "update"]
}
path "secret/data/changing-locks/airlock-proof/*" {
  capabilities = ["read"]
}
POLICY

vault_cmd policy write changing-locks-airlock-reader - <<'POLICY'
path "secret/metadata/changing-locks/static" {
  capabilities = ["read", "list"]
}
path "secret/metadata/changing-locks/static/*" {
  capabilities = ["read", "list"]
}
path "secret/data/changing-locks/static/*" {
  capabilities = ["read"]
}
POLICY

vault_cmd policy write changing-locks-airlock-writer - <<'POLICY'
path "secret/data/changing-locks/static/*" {
  capabilities = ["create", "update"]
}
path "secret/metadata/changing-locks/static/*" {
  capabilities = ["create", "update"]
}
POLICY

vault_cmd policy write changing-locks-airlock-verifier - <<'POLICY'
path "secret/metadata/changing-locks/static" {
  capabilities = ["read", "list"]
}
path "secret/metadata/changing-locks/static/*" {
  capabilities = ["read", "list"]
}
path "secret/data/changing-locks/static/*" {
  capabilities = ["read"]
}
POLICY

vault_cmd policy write changing-locks-airlock-attestor - <<'POLICY'
path "secret/data/changing-locks/airlock-proof/*" {
  capabilities = ["create"]
}
POLICY

vault_cmd policy write changing-locks-credential-rotator - <<'POLICY'
path "auth/approle/role/backend-app/role-id" {
  capabilities = ["read"]
}
path "auth/approle/role/backend-app/secret-id" {
  capabilities = ["update"]
}
path "auth/approle/role/migration-controller/role-id" {
  capabilities = ["read"]
}
path "auth/approle/role/migration-controller/secret-id" {
  capabilities = ["update"]
}
path "auth/approle/role/airlock-reader/role-id" {
  capabilities = ["read"]
}
path "auth/approle/role/airlock-reader/secret-id" {
  capabilities = ["update"]
}
path "auth/approle/role/airlock-writer/role-id" {
  capabilities = ["read"]
}
path "auth/approle/role/airlock-writer/secret-id" {
  capabilities = ["update"]
}
path "auth/approle/role/airlock-verifier/role-id" {
  capabilities = ["read"]
}
path "auth/approle/role/airlock-verifier/secret-id" {
  capabilities = ["update"]
}
path "auth/approle/role/airlock-attestor/role-id" {
  capabilities = ["read"]
}
path "auth/approle/role/airlock-attestor/secret-id" {
  capabilities = ["update"]
}
path "auth/approle/role/credential-rotator/role-id" {
  capabilities = ["read"]
}
path "auth/approle/role/credential-rotator/secret-id" {
  capabilities = ["update"]
}
POLICY

vault_cmd write auth/approle/role/backend-app \
  token_policies=changing-locks-app \
  token_ttl=1h \
  token_max_ttl=4h \
  secret_id_ttl=24h \
  secret_id_num_uses=0 >/dev/null

vault_cmd write auth/approle/role/credential-rotator \
  token_policies=changing-locks-credential-rotator \
  token_ttl=15m \
  token_max_ttl=15m \
  secret_id_ttl=24h \
  secret_id_num_uses=0 >/dev/null

write_scoped_credential() {
  local role="$1" policy="$2" output="$3" ttl="${4:-10m}"
  vault_cmd write "auth/approle/role/${role}" \
    token_policies="${policy}" token_ttl="${ttl}" token_max_ttl="${ttl}" \
    secret_id_ttl=24h secret_id_num_uses=0 >/dev/null
  local role_id secret_id
  role_id="$(vault_cmd read -field=role_id "auth/approle/role/${role}/role-id")"
  secret_id="$(vault_cmd write -field=secret_id -f "auth/approle/role/${role}/secret-id")"
  umask 077
  jq -n --arg role_id "${role_id}" --arg secret_id "${secret_id}" \
    '{role_id: $role_id, secret_id: $secret_id}' > "${output}"
  chmod 600 "${output}"
}

write_scoped_credential migration-controller changing-locks-controller "${CONTROLLER_FILE}" 1h
write_scoped_credential airlock-reader changing-locks-airlock-reader "${AIRLOCK_READER_FILE}"
write_scoped_credential airlock-writer changing-locks-airlock-writer "${AIRLOCK_WRITER_FILE}"
write_scoped_credential airlock-verifier changing-locks-airlock-verifier "${AIRLOCK_VERIFIER_FILE}"
write_scoped_credential airlock-attestor changing-locks-airlock-attestor "${AIRLOCK_ATTESTOR_FILE}"

ROTATOR_ROLE_ID="$(vault_cmd read -field=role_id auth/approle/role/credential-rotator/role-id)"
ROTATOR_SECRET_ID="$(vault_cmd write -field=secret_id -f auth/approle/role/credential-rotator/secret-id)"
umask 077
jq -n --arg role_id "${ROTATOR_ROLE_ID}" --arg secret_id "${ROTATOR_SECRET_ID}" \
  '{role_id: $role_id, secret_id: $secret_id}' > "${ROTATOR_FILE}"
chmod 600 "${ROTATOR_FILE}"

ROLE_ID="$(vault_cmd read -field=role_id auth/approle/role/backend-app/role-id)"
SECRET_ID="$(vault_cmd write -field=secret_id -f auth/approle/role/backend-app/secret-id)"
umask 077
jq -n --arg role_id "${ROLE_ID}" --arg secret_id "${SECRET_ID}" \
  '{role_id: $role_id, secret_id: $secret_id}' > "${APPROLE_FILE}"
chmod 600 "${APPROLE_FILE}"

echo "Verifying KV, Transit, PKI, AppRole, and dynamic database credentials..."
APP_TOKEN="$(vault_cmd write -field=token auth/approle/login role_id="${ROLE_ID}" secret_id="${SECRET_ID}")"

app_vault_cmd() {
  docker compose -f "${COMPOSE_FILE}" exec -T \
    -e VAULT_TOKEN="${APP_TOKEN}" vault-oss vault "$@"
}

app_vault_cmd kv get -field=environment secret/changing-locks/config | grep -qx 'oss-baseline'

PLAINTEXT_B64="$(printf 'goldie-locks-phase-1' | openssl base64 -A)"
CIPHERTEXT="$(app_vault_cmd write -field=ciphertext transit/encrypt/customer-data plaintext="${PLAINTEXT_B64}")"
DECRYPTED_B64="$(app_vault_cmd write -field=plaintext transit/decrypt/customer-data ciphertext="${CIPHERTEXT}")"
DECRYPTED="$(printf '%s' "${DECRYPTED_B64}" | openssl base64 -A -d)"
test "${DECRYPTED}" = "goldie-locks-phase-1"

app_vault_cmd write -format=json pki/issue/backend-app \
  common_name=backend.local ttl=1h | jq -e '.data.certificate | length > 0' >/dev/null

DB_CREDS="$(app_vault_cmd read -format=json database/creds/backend-app)"
DB_USERNAME="$(jq -er '.data.username' <<<"${DB_CREDS}")"
DB_PASSWORD="$(jq -er '.data.password' <<<"${DB_CREDS}")"
DB_LEASE_ID="$(jq -er '.lease_id' <<<"${DB_CREDS}")"
docker compose -f "${COMPOSE_FILE}" exec -T \
  -e PGPASSWORD="${DB_PASSWORD}" postgres \
  psql -h 127.0.0.1 -U "${DB_USERNAME}" -d changing_locks \
  -c 'SELECT count(*) FROM demo_items;' >/dev/null
vault_cmd lease revoke "${DB_LEASE_ID}" >/dev/null
if docker compose -f "${COMPOSE_FILE}" exec -T \
  -e PGPASSWORD="${DB_PASSWORD}" postgres \
  psql -h 127.0.0.1 -U "${DB_USERNAME}" -d changing_locks \
  -c 'SELECT 1;' >/dev/null 2>&1; then
  echo "ERROR: Revoked dynamic database credential still works." >&2
  exit 1
fi

echo
echo "Vault OSS baseline is operational."
echo "  API/UI:       http://127.0.0.1:8220"
echo "  API port:     8220 (host) -> 8200 (container)"
echo "  PostgreSQL:   internal only (postgres:5432)"
echo "  Engines:      KV v2, Transit, PKI, Database"
echo "  Authentication: AppRole"
echo "  Bootstrap files: ${SECRETS_DIR} (mode 0700, ignored)"
