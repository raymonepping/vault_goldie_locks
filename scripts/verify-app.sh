#!/usr/bin/env bash
set -euo pipefail

APP_URL="${APP_URL:-http://127.0.0.1:$(grep -hE "^GOLD_PORT_WEB=" "$(dirname "$0")/../config/defaults.env" "$(dirname "$0")/../.env" 2>/dev/null | tail -1 | cut -d= -f2)}"
PROBE_NAME="integration-probe-$(date +%s)"
PROBE_VALUE="transit-proof-$(openssl rand -hex 8)"
UPDATED_VALUE="transit-update-$(openssl rand -hex 8)"

echo "Verifying application health and trust status..."
curl -fsS "${APP_URL}/api/health" | jq -e '.status == "ok"' >/dev/null
STATUS_BEFORE="$(curl -fsS "${APP_URL}/api/status")"
jq -e '.status == "operational" and
  (.app.activeVault == "oss" or .app.activeVault == "enterprise") and
  .database.ready == true and
  .trustPlanes.enterprise.namespace == "app-production"' \
  <<<"${STATUS_BEFORE}" >/dev/null
jq -e '[.. | objects | has("password") or has("secret_id") or has("role_id") or has("leaseId")] | any | not' \
  <<<"${STATUS_BEFORE}" >/dev/null
CERT_GENERATION_BEFORE="$(jq -r '.pki.generation' <<<"${STATUS_BEFORE}")"
DB_ROTATIONS_BEFORE="$(jq -r '.metrics.databaseRotations' <<<"${STATUS_BEFORE}")"
EXPECTED_SOURCE="$(jq -er '.transit.source' <<<"${STATUS_BEFORE}")"

if [ "$(jq -r '.migration.enterpriseClientDisabled // false' <<<"${STATUS_BEFORE}")" = "true" ]; then
  jq -e '.trustPlanes.enterprise.disabled == true and .trustPlanes.enterprise.role == "client-disabled"' \
    <<<"${STATUS_BEFORE}" >/dev/null
else
  ENTERPRISE_PROOF="$(curl -fsS -X POST "${APP_URL}/api/actions/validate-enterprise" \
    -H 'content-type: application/json' --data '{}')"
  jq -e '.enterprise.connected == true and .enterprise.namespace == "app-production" and
    .enterprise.targetVault == "enterprise"' <<<"${ENTERPRISE_PROOF}" >/dev/null
fi

CREATE_RESULT="$(curl -fsS -X POST "${APP_URL}/api/items" \
  -H 'content-type: application/json' \
  --data "$(jq -nc --arg name "${PROBE_NAME}" --arg value "${PROBE_VALUE}" '{name:$name,value:$value}')")"
ITEM_ID="$(jq -er '.id' <<<"${CREATE_RESULT}")"

# The superuser over the container's socket: this reads what is stored, it
# does not test a credential.
STORED_VALUE="$(podman exec gold-postgres psql -U postgres -d changing_locks -Atc \
  "SELECT encrypted_value FROM demo_items WHERE id = ${ITEM_ID}")"
if [ "${EXPECTED_SOURCE}" = "vault-ent" ]; then
  case "${STORED_VALUE}" in
    vault-transit://vault-ent/app-production/customer-data/*) ;;
    *) echo "ERROR: Database value is not a Vault Enterprise Transit envelope." >&2; exit 1 ;;
  esac
else
  case "${STORED_VALUE}" in
    vault-transit://vault-oss/root/customer-data/*) ;;
    *) echo "ERROR: Database value is not a Vault OSS Transit envelope." >&2; exit 1 ;;
  esac
fi
if [[ "${STORED_VALUE}" == *"${PROBE_VALUE}"* ]]; then
  echo "ERROR: Plaintext was persisted in the database." >&2
  exit 1
fi

ITEMS="$(curl -fsS "${APP_URL}/api/items")"
jq -e --arg id "${ITEM_ID}" --arg value "${PROBE_VALUE}" --arg source "${EXPECTED_SOURCE}" \
  '.items[] | select((.id | tostring) == $id and .value == $value and .encryption.source == $source)' \
  <<<"${ITEMS}" >/dev/null

curl -fsS -X PUT "${APP_URL}/api/items/${ITEM_ID}" \
  -H 'content-type: application/json' \
  --data "$(jq -nc --arg name "${PROBE_NAME}-updated" --arg value "${UPDATED_VALUE}" '{name:$name,value:$value}')" \
  | jq -e --arg id "${ITEM_ID}" '(.id | tostring) == $id' >/dev/null
ITEMS="$(curl -fsS "${APP_URL}/api/items")"
jq -e --arg id "${ITEM_ID}" --arg value "${UPDATED_VALUE}" --arg source "${EXPECTED_SOURCE}" \
  '.items[] | select((.id | tostring) == $id and .value == $value and .encryption.source == $source)' \
  <<<"${ITEMS}" >/dev/null

echo "Verifying atomic database rotation and old-lease revocation..."
ROTATION="$(curl -fsS -X POST "${APP_URL}/api/actions/rotate-database" -H 'content-type: application/json' --data '{}')"
jq -e '.database.ready == true and .database.previousRevokedIdentity != null' <<<"${ROTATION}" >/dev/null

echo "Verifying in-memory TLS certificate reload..."
RENEWAL="$(curl -fsS -X POST "${APP_URL}/api/actions/renew-certificate" -H 'content-type: application/json' --data '{}')"
jq -e --argjson previous "${CERT_GENERATION_BEFORE}" '.pki.generation > $previous' <<<"${RENEWAL}" >/dev/null

echo "Verifying ephemeral Transit round-trip proof..."
TRANSIT_PROOF="$(curl -fsS -X POST "${APP_URL}/api/actions/test-transit" -H 'content-type: application/json' --data '{}')"
jq -e --arg source "${EXPECTED_SOURCE}" '.verified == true and .source == $source and .keyVersion >= 1' <<<"${TRANSIT_PROOF}" >/dev/null

curl -fsS -X DELETE "${APP_URL}/api/items/${ITEM_ID}" >/dev/null
STATUS_AFTER="$(curl -fsS "${APP_URL}/api/status")"
jq -e --argjson previous "${DB_ROTATIONS_BEFORE}" \
  --arg started_at "$(jq -r '.metrics.startedAt' <<<"${STATUS_BEFORE}")" \
  '.metrics.errors == 0 and .metrics.startedAt == $started_at and .metrics.databaseRotations > $previous and .metrics.databaseRevocations > 0' \
  <<<"${STATUS_AFTER}" >/dev/null

# Capture first: `podman logs | grep -q` fails under pipefail (SIGPIPE).
BACKEND_LOGS="$(podman logs gold-backend 2>&1)"
if grep -Fq "${PROBE_VALUE}" <<<"${BACKEND_LOGS}"; then
  echo "ERROR: Probe plaintext appeared in backend logs." >&2
  exit 1
fi
if grep -Fq "${UPDATED_VALUE}" <<<"${BACKEND_LOGS}"; then
  echo "ERROR: Updated plaintext appeared in backend logs." >&2
  exit 1
fi

echo "PASS: CRUD, encrypted persistence, ${EXPECTED_SOURCE} Transit routing/proof, pool rotation/revocation, and in-process TLS reload are operational."
