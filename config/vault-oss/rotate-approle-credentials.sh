#!/bin/sh
set -eu

OSS_ADDR="${VAULT_OSS_ADDR:-http://vault-oss:8200}"
ENTERPRISE_ADDR="${VAULT_ENT_ADDR:-http://vault-haproxy:8210}"
ENTERPRISE_NAMESPACE="${VAULT_ENT_NAMESPACE:-app-production}"
ROTATION_INTERVAL_SECONDS="${ROTATION_INTERVAL_SECONDS:-43200}"
ROTATION_TIMESTAMP_FILE="${ROTATION_TIMESTAMP_FILE:-/credentials/approle-rotation.timestamp}"

json_value() {
  field_name="$1"
  file_name="$2"
  sed -n "s/.*\"${field_name}\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "${file_name}" | head -n 1
}

rotator_login() {
  address="$1"
  namespace="$2"
  credential_file="$3"
  role_id="$(json_value role_id "${credential_file}")"
  secret_id="$(json_value secret_id "${credential_file}")"
  VAULT_ADDR="${address}" VAULT_NAMESPACE="${namespace}" VAULT_TOKEN= \
    vault write -field=token auth/approle/login role_id="${role_id}" secret_id="${secret_id}"
}

rotate_credential() {
  cluster_label="$1"
  address="$2"
  namespace="$3"
  rotator_token="$4"
  role_name="$5"
  output_file="$6"

  role_id="$(VAULT_ADDR="${address}" VAULT_NAMESPACE="${namespace}" VAULT_TOKEN="${rotator_token}" \
    vault read -field=role_id "auth/approle/role/${role_name}/role-id")"
  secret_id="$(VAULT_ADDR="${address}" VAULT_NAMESPACE="${namespace}" VAULT_TOKEN="${rotator_token}" \
    vault write -field=secret_id -f "auth/approle/role/${role_name}/secret-id")"

  umask 077
  printf '{"role_id":"%s","secret_id":"%s"}\n' "${role_id}" "${secret_id}" > "${output_file}"
  chmod 600 "${output_file}"

  verification_token="$(VAULT_ADDR="${address}" VAULT_NAMESPACE="${namespace}" VAULT_TOKEN= \
    vault write -field=token auth/approle/login role_id="${role_id}" secret_id="${secret_id}")"
  VAULT_ADDR="${address}" VAULT_NAMESPACE="${namespace}" VAULT_TOKEN="${verification_token}" \
    vault token revoke -self >/dev/null

  echo "Rotated ${cluster_label}/${role_name}."
}

rotate_all() {
  oss_token="$(rotator_login "${OSS_ADDR}" "" /credentials/vault-oss-rotator.json)"
  enterprise_token="$(rotator_login "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" /credentials/vault-ent-rotator.json)"

  rotate_credential oss "${OSS_ADDR}" "" "${oss_token}" backend-app /credentials/vault-oss-approle.json
  rotate_credential oss "${OSS_ADDR}" "" "${oss_token}" migration-controller /credentials/vault-oss-controller.json
  rotate_credential oss "${OSS_ADDR}" "" "${oss_token}" airlock-reader /credentials/vault-oss-airlock-reader.json
  rotate_credential oss "${OSS_ADDR}" "" "${oss_token}" airlock-writer /credentials/vault-oss-airlock-writer.json
  rotate_credential oss "${OSS_ADDR}" "" "${oss_token}" airlock-verifier /credentials/vault-oss-airlock-verifier.json
  rotate_credential oss "${OSS_ADDR}" "" "${oss_token}" airlock-attestor /credentials/vault-oss-airlock-attestor.json

  rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" "${enterprise_token}" backend-app /credentials/vault-ent-approle.json
  rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" "${enterprise_token}" migration-controller /credentials/vault-ent-controller.json
  rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" "${enterprise_token}" airlock-reader /credentials/vault-ent-airlock-reader.json
  rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" "${enterprise_token}" airlock-writer /credentials/vault-ent-airlock-writer.json
  rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" "${enterprise_token}" airlock-verifier /credentials/vault-ent-airlock-verifier.json
  rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" "${enterprise_token}" airlock-attestor /credentials/vault-ent-airlock-attestor.json

  rotate_credential oss "${OSS_ADDR}" "" "${oss_token}" credential-rotator /credentials/vault-oss-rotator.json
  rotate_credential enterprise "${ENTERPRISE_ADDR}" "${ENTERPRISE_NAMESPACE}" "${enterprise_token}" credential-rotator /credentials/vault-ent-rotator.json

  VAULT_ADDR="${OSS_ADDR}" VAULT_NAMESPACE= VAULT_TOKEN="${oss_token}" vault token revoke -self >/dev/null
  VAULT_ADDR="${ENTERPRISE_ADDR}" VAULT_NAMESPACE="${ENTERPRISE_NAMESPACE}" VAULT_TOKEN="${enterprise_token}" \
    vault token revoke -self >/dev/null

  date -u +%Y-%m-%dT%H:%M:%SZ > "${ROTATION_TIMESTAMP_FILE}"
  chmod 600 "${ROTATION_TIMESTAMP_FILE}"
  cp "${ROTATION_TIMESTAMP_FILE}" /tmp/rotation-last-success
  echo "PASS: All AppRole credentials were rotated and verified."
}

while true; do
  rotate_all
  sleep "${ROTATION_INTERVAL_SECONDS}"
done
