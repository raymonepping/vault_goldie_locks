#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
REFERENCE_ROOT="${VAULT_REFERENCE_ROOT:-${PROJECT_ROOT}/../vault_reference}"
REFERENCE_INIT_FILE="${VAULT_REFERENCE_INIT_FILE:-${REFERENCE_ROOT}/vault-1/init.txt}"
SECRETS_DIR="${PROJECT_ROOT}/.secrets"
APPROLE_FILE="${SECRETS_DIR}/vault-ent-approle.json"
ROTATOR_FILE="${SECRETS_DIR}/vault-ent-rotator.json"
CONTROLLER_FILE="${SECRETS_DIR}/vault-ent-controller.json"
AIRLOCK_READER_FILE="${SECRETS_DIR}/vault-ent-airlock-reader.json"
AIRLOCK_WRITER_FILE="${SECRETS_DIR}/vault-ent-airlock-writer.json"
AIRLOCK_VERIFIER_FILE="${SECRETS_DIR}/vault-ent-airlock-verifier.json"
AIRLOCK_ATTESTOR_FILE="${SECRETS_DIR}/vault-ent-airlock-attestor.json"
ENT_CA_FILE="${SECRETS_DIR}/vault-ent-ca.pem"
OSS_CA_FILE="${SECRETS_DIR}/vault-oss-ca.pem"
TRUST_BUNDLE_FILE="${SECRETS_DIR}/vault-trust-bundle.pem"
POSTGRES_PASSWORD_FILE="${SECRETS_DIR}/postgres-admin-password"

export VAULT_ADDR="${VAULT_ENT_HOST_ADDR:-http://127.0.0.1:8210}"
ENTERPRISE_NAMESPACE="${VAULT_ENT_NAMESPACE:-app-production}"

for command in vault jq openssl docker; do
  command -v "${command}" >/dev/null 2>&1 || {
    echo "ERROR: Required command '${command}' is not installed." >&2
    exit 1
  }
done

if [ ! -s "${REFERENCE_INIT_FILE}" ]; then
  echo "ERROR: Vault Reference initialization file is missing: ${REFERENCE_INIT_FILE}" >&2
  exit 1
fi
if [ ! -s "${POSTGRES_PASSWORD_FILE}" ]; then
  echo "ERROR: Goldie Locks PostgreSQL password file is missing: ${POSTGRES_PASSWORD_FILE}" >&2
  exit 1
fi

ROOT_TOKEN="$(awk '/^Initial Root Token:/ {print $NF; exit}' "${REFERENCE_INIT_FILE}")"
if [ -z "${ROOT_TOKEN}" ]; then
  echo "ERROR: Could not parse the Vault Reference root token." >&2
  exit 1
fi
export VAULT_TOKEN="${ROOT_TOKEN}"

mkdir -p "${SECRETS_DIR}"
chmod 700 "${SECRETS_DIR}"

v() { vault "$@"; }
vns() { VAULT_NAMESPACE="${ENTERPRISE_NAMESPACE}" vault "$@"; }

secret_mount_exists() {
  vns secrets list -format=json | jq -e --arg path "$1/" 'has($path)' >/dev/null
}

auth_mount_exists() {
  vns auth list -format=json | jq -e --arg path "$1/" 'has($path)' >/dev/null
}

echo "Validating Vault Enterprise primary at ${VAULT_ADDR}..."
HEALTH="$(curl -fsS "${VAULT_ADDR}/v1/sys/health")"
jq -e '.initialized == true and .sealed == false and .enterprise == true and .standby == false' \
  <<<"${HEALTH}" >/dev/null

echo "Provisioning namespace ${ENTERPRISE_NAMESPACE}/..."
if ! v namespace list -format=json | \
     jq -e --arg namespace "${ENTERPRISE_NAMESPACE}/" 'index($namespace) != null' >/dev/null; then
  v namespace create "${ENTERPRISE_NAMESPACE}" >/dev/null
fi

secret_mount_exists secret || vns secrets enable -path=secret -version=2 kv >/dev/null
secret_mount_exists transit || vns secrets enable transit >/dev/null
secret_mount_exists pki || vns secrets enable pki >/dev/null
secret_mount_exists database || vns secrets enable database >/dev/null
auth_mount_exists approle || vns auth enable approle >/dev/null

if ! vns kv get secret/changing-locks/config >/dev/null 2>&1; then
  DEMO_SERVICE_TOKEN="$(openssl rand -hex 24)"
  vns kv put secret/changing-locks/config \
    app_name=changing-locks \
    environment=enterprise-target \
    active_vault=enterprise \
    namespace="${ENTERPRISE_NAMESPACE}" \
    transit_key=customer-data \
    demo_service_token="${DEMO_SERVICE_TOKEN}" >/dev/null
fi

if ! vns read transit/keys/customer-data >/dev/null 2>&1; then
  vns write -f transit/keys/customer-data \
    type=aes256-gcm96 exportable=false allow_plaintext_backup=false >/dev/null
fi

vns secrets tune -max-lease-ttl=87600h pki >/dev/null
if ! vns list -format=json pki/issuers 2>/dev/null | jq -e 'length > 0' >/dev/null; then
  vns write -format=json pki/root/generate/internal \
    common_name="Changing the Locks Enterprise Root CA" \
    issuer_name=enterprise-root-ca \
    ttl=87600h >/dev/null
fi
vns write pki/roles/backend-app \
  allowed_domains=backend.local \
  allow_subdomains=true \
  allow_bare_domains=true \
  max_ttl=72h >/dev/null
vns read -field=certificate pki/cert/ca > "${ENT_CA_FILE}"
chmod 644 "${ENT_CA_FILE}"
if [ ! -s "${OSS_CA_FILE}" ]; then
  echo "ERROR: Vault OSS CA is missing: ${OSS_CA_FILE}" >&2
  exit 1
fi
awk '1' "${OSS_CA_FILE}" "${ENT_CA_FILE}" > "${TRUST_BUNDLE_FILE}"
chmod 644 "${TRUST_BUNDLE_FILE}"

POSTGRES_PASSWORD="$(tr -d '\r\n' < "${POSTGRES_PASSWORD_FILE}")"
vns write database/config/postgresql \
  plugin_name=postgresql-database-plugin \
  allowed_roles=backend-app \
  connection_url='postgresql://{{username}}:{{password}}@goldie-postgres:5432/changing_locks?sslmode=disable' \
  username_template='{{ printf "v-ent-%s-%s-%s" (.RoleName | truncate 12) (random 8) (unix_time) | truncate 63 }}' \
  username=vaultadmin \
  password="${POSTGRES_PASSWORD}" >/dev/null

CREATION_STATEMENTS="CREATE ROLE \"{{name}}\" WITH LOGIN PASSWORD '{{password}}' VALID UNTIL '{{expiration}}'; GRANT CONNECT ON DATABASE changing_locks TO \"{{name}}\"; GRANT USAGE ON SCHEMA public TO \"{{name}}\"; GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO \"{{name}}\"; GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO \"{{name}}\";"
vns write database/roles/backend-app \
  db_name=postgresql \
  creation_statements="${CREATION_STATEMENTS}" \
  default_ttl=1h \
  max_ttl=4h >/dev/null

vns policy write changing-locks-app - <<'POLICY'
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

vns policy write changing-locks-controller - <<'POLICY'
path "secret/data/changing-locks/migration" {
  capabilities = ["create", "read", "update"]
}
path "secret/data/changing-locks/airlock-proof/*" {
  capabilities = ["read"]
}
POLICY

vns policy write changing-locks-airlock-reader - <<'POLICY'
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

vns policy write changing-locks-airlock-writer - <<'POLICY'
path "secret/data/changing-locks/static/*" {
  capabilities = ["create", "update"]
}
path "secret/metadata/changing-locks/static/*" {
  capabilities = ["create", "update"]
}
POLICY

vns policy write changing-locks-airlock-verifier - <<'POLICY'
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

vns policy write changing-locks-airlock-attestor - <<'POLICY'
path "secret/data/changing-locks/airlock-proof/*" {
  capabilities = ["create"]
}
POLICY

vns policy write changing-locks-credential-rotator - <<'POLICY'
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

if ! vns kv get secret/changing-locks/migration >/dev/null 2>&1; then
  vns kv put secret/changing-locks/migration \
    version=4 \
    pki=oss \
    database=oss \
    transit_writes=oss \
    kv=oss \
    oss_retired=false \
    enterprise_client_disabled=false \
    direction=to-enterprise \
    updated_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)" >/dev/null
fi

vns write auth/approle/role/backend-app \
  token_policies=changing-locks-app \
  token_ttl=1h \
  token_max_ttl=4h \
  secret_id_ttl=24h \
  secret_id_num_uses=0 >/dev/null

vns write auth/approle/role/credential-rotator \
  token_policies=changing-locks-credential-rotator \
  token_ttl=15m \
  token_max_ttl=15m \
  secret_id_ttl=24h \
  secret_id_num_uses=0 >/dev/null

write_scoped_credential() {
  local role="$1" policy="$2" output="$3" ttl="${4:-10m}"
  vns write "auth/approle/role/${role}" \
    token_policies="${policy}" token_ttl="${ttl}" token_max_ttl="${ttl}" \
    secret_id_ttl=24h secret_id_num_uses=0 >/dev/null
  local role_id secret_id
  role_id="$(vns read -field=role_id "auth/approle/role/${role}/role-id")"
  secret_id="$(vns write -field=secret_id -f "auth/approle/role/${role}/secret-id")"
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

ROTATOR_ROLE_ID="$(vns read -field=role_id auth/approle/role/credential-rotator/role-id)"
ROTATOR_SECRET_ID="$(vns write -field=secret_id -f auth/approle/role/credential-rotator/secret-id)"
umask 077
jq -n --arg role_id "${ROTATOR_ROLE_ID}" --arg secret_id "${ROTATOR_SECRET_ID}" \
  '{role_id: $role_id, secret_id: $secret_id}' > "${ROTATOR_FILE}"
chmod 600 "${ROTATOR_FILE}"

ROLE_ID="$(vns read -field=role_id auth/approle/role/backend-app/role-id)"
SECRET_ID="$(vns write -field=secret_id -f auth/approle/role/backend-app/secret-id)"
umask 077
jq -n --arg role_id "${ROLE_ID}" --arg secret_id "${SECRET_ID}" \
  '{role_id: $role_id, secret_id: $secret_id}' > "${APPROLE_FILE}"
chmod 600 "${APPROLE_FILE}"

echo "Verifying namespace-scoped AppRole and engines..."
APP_TOKEN="$(VAULT_TOKEN= vns write -field=token auth/approle/login role_id="${ROLE_ID}" secret_id="${SECRET_ID}")"
app_vns() { VAULT_NAMESPACE="${ENTERPRISE_NAMESPACE}" VAULT_TOKEN="${APP_TOKEN}" vault "$@"; }

app_vns kv get -field=environment secret/changing-locks/config | grep -qx enterprise-target
PLAINTEXT_B64="$(printf 'goldie-locks-enterprise-target' | openssl base64 -A)"
CIPHERTEXT="$(app_vns write -field=ciphertext transit/encrypt/customer-data plaintext="${PLAINTEXT_B64}")"
DECRYPTED_B64="$(app_vns write -field=plaintext transit/decrypt/customer-data ciphertext="${CIPHERTEXT}")"
test "$(printf '%s' "${DECRYPTED_B64}" | openssl base64 -A -d)" = 'goldie-locks-enterprise-target'
app_vns write -format=json pki/issue/backend-app common_name=backend.local ttl=1h | \
  jq -e '.data.certificate | length > 0' >/dev/null

DB_CREDS="$(app_vns read -format=json database/creds/backend-app)"
DB_USERNAME="$(jq -er '.data.username' <<<"${DB_CREDS}")"
DB_PASSWORD="$(jq -er '.data.password' <<<"${DB_CREDS}")"
DB_LEASE_ID="$(jq -er '.lease_id' <<<"${DB_CREDS}")"
docker compose -f "${PROJECT_ROOT}/docker-compose.yml" exec -T \
  -e PGPASSWORD="${DB_PASSWORD}" postgres \
  psql -h 127.0.0.1 -U "${DB_USERNAME}" -d changing_locks -c 'SELECT 1;' >/dev/null
VAULT_NAMESPACE="${ENTERPRISE_NAMESPACE}" v lease revoke "${DB_LEASE_ID}" >/dev/null

unset ROOT_TOKEN VAULT_TOKEN APP_TOKEN POSTGRES_PASSWORD DB_PASSWORD SECRET_ID CANDIDATE_SECRET_ID

echo
echo "PASS: Vault Enterprise target is provisioned and validated."
echo "  Endpoint:      ${VAULT_ADDR}"
echo "  Namespace:     ${ENTERPRISE_NAMESPACE}/"
echo "  Engines:       KV v2, Transit, PKI, Database"
echo "  Authentication: AppRole"
echo "  App authority: unchanged by provisioning"
