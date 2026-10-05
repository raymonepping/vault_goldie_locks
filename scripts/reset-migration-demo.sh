#!/usr/bin/env bash
set -euo pipefail

APP_URL="${APP_URL:-http://127.0.0.1:$(grep -hE "^GOLD_PORT_WEB=" "$(dirname "$0")/../config/defaults.env" "$(dirname "$0")/../.env" 2>/dev/null | tail -1 | cut -d= -f2)}"

post() {
  local body="${2-}"
  [ -n "${body}" ] || body='{}'
  curl -fsS -X POST "${APP_URL}$1" -H 'content-type: application/json' --data "${body}"
}

STATUS="$(curl -fsS "${APP_URL}/api/status")"
if jq -e '.migration.ossComplete == true and .migration.enterpriseClientDisabled == true' \
  <<<"${STATUS}" >/dev/null; then
  echo "PASS: Application is already fully portable back to OSS."
  exit 0
fi

echo "Preparing OSS as the reverse-migration target..."
post /api/migration/reverse/reactivate-oss >/dev/null
echo "Moving PKI authority back to OSS..."
post /api/migration/reverse/cutover-pki >/dev/null
echo "Moving the dynamic database pool back to OSS..."
post /api/migration/reverse/cutover-database >/dev/null
echo "Switching new Transit writes back to OSS..."
post /api/migration/reverse/cutover-transit >/dev/null

while :; do
  STATUS="$(curl -fsS "${APP_URL}/api/status")"
  REMAINING="$(jq -er '.transit.enterpriseEncryptedRecords' <<<"${STATUS}")"
  [ "${REMAINING}" -eq 0 ] && break
  echo "Re-encrypting Enterprise records through OSS (${REMAINING} remaining)..."
  post /api/migration/reverse/migrate-records '{"batchSize":25}' >/dev/null
done

echo "Returning static KV state through AirLock..."
AIRLOCK_RESULT="$(post /api/airlock/push '{"direction":"to-oss","history":"all"}')"
AIRLOCK_RUN_ID="$(jq -er '.runId' <<<"${AIRLOCK_RESULT}")"

echo "Restoring OSS KV authority..."
post /api/migration/reverse/cutover-kv "$(jq -cn --arg run_id "${AIRLOCK_RUN_ID}" '{airlockRunId:$run_id}')" >/dev/null
echo "Disabling only the application's Enterprise client (Vault Enterprise remains available)..."
post /api/migration/reverse/disable-enterprise-client >/dev/null

STATUS="$(curl -fsS "${APP_URL}/api/status")"
jq -e '.app.activeVault == "oss" and
  .migration.ossComplete == true and
  .migration.enterpriseClientDisabled == true and
  .pki.source == "vault-oss" and
  .database.source == "vault-oss" and
  .transit.source == "vault-oss" and
  .transit.enterpriseEncryptedRecords == 0' <<<"${STATUS}" >/dev/null

echo "PASS: PKI, database, Transit, records, and KV moved back to OSS; only the app's Enterprise client is disabled."
