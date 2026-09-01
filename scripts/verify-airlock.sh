#!/usr/bin/env bash
set -euo pipefail

APP_URL="${APP_URL:-http://127.0.0.1:8240}"

STATUS="$(curl -fsS "${APP_URL}/api/status")"
ACTIVE="$(jq -er '.app.activeVault' <<<"${STATUS}")"
if [ "${ACTIVE}" = "enterprise" ]; then
  DIRECTION=to-enterprise
  OPPOSITE=to-oss
else
  DIRECTION=to-oss
  OPPOSITE=to-enterprise
fi

echo "Verifying value-free AirLock inventories..."
SOURCE_INVENTORY="$(curl -fsS "${APP_URL}/api/airlock/inventory?direction=${DIRECTION}")"
TARGET_INVENTORY="$(curl -fsS "${APP_URL}/api/airlock/inventory?direction=${OPPOSITE}")"
jq -e '.paths | length > 0' <<<"${SOURCE_INVENTORY}" >/dev/null

SOURCE_SHAPE="$(jq -c '[.paths[] | {path, currentVersion, recoverableVersions}]' <<<"${SOURCE_INVENTORY}")"
TARGET_SHAPE="$(jq -c '[.paths[] | {path, currentVersion, recoverableVersions}]' <<<"${TARGET_INVENTORY}")"
test "${SOURCE_SHAPE}" = "${TARGET_SHAPE}"

echo "Verifying idempotent all-version transfer and memory-only proof..."
RESULT="$(curl -fsS -X POST "${APP_URL}/api/airlock/push" \
  -H 'content-type: application/json' \
  --data "{\"direction\":\"${DIRECTION}\",\"history\":\"all\"}")"
jq -e '
  .verified == true and
  .paths > 0 and
  .versionsWritten == 0 and
  .versionsSkipped > 0 and
  ([.evidence[] | has("data") or has("value") or has("hmac")] | any | not)
' <<<"${RESULT}" >/dev/null

FINAL="$(curl -fsS "${APP_URL}/api/status")"
jq -e --arg direction "${DIRECTION}" '
  .status == "operational" and
  .metrics.errors == 0 and
  .airlock.proof.verified == true and
  .airlock.proof.direction == $direction
' <<<"${FINAL}" >/dev/null

echo "PASS: AirLock inventories match; all recoverable KV versions are verified with no value-bearing evidence."
