#!/usr/bin/env bash
# scripts/verify-airlock-policies.sh — the application token cannot write
# control state or evidence; the controller can; the attestor is create-only.
#
# Logs in *inside* each cluster's rotator container, with the role-id and
# secret-id the rotator keeps there: the AppRoles are bound to the
# gold-internal subnet, and no secret-id ever reaches the host. Every token is
# revoked straight after its capability check.
set -euo pipefail
# shellcheck source=scripts/names.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/names.sh"
PROBE_RUN_ID="00000000-0000-4000-8000-000000000000"
PROOF="secret/data/changing-locks/airlock-proof/${PROBE_RUN_ID}"

# caps <cluster> <role> → JSON of sys/capabilities-self for the three paths
caps() {
  podman exec -e PROOF="$PROOF" "$(gold_container "$1-rotator")" sh -c '
    d=/run/approle/'"$2"'
    t=$(vault write -field=token auth/approle/login role_id="$(cat $d/role-id)" secret_id="$(cat $d/secret-id)") || exit 1
    VAULT_TOKEN=$t vault write -format=json sys/capabilities-self \
      paths=secret/data/changing-locks/migration \
      paths=secret/data/changing-locks/static/customer-api \
      paths="$PROOF"
    rc=$?
    VAULT_TOKEN=$t vault token revoke -self >/dev/null 2>&1
    exit $rc'
}

verify_cluster() {
  local c=$1 label=$2 out
  echo "Verifying ${label} application/control-plane policy separation..."
  out=$(caps "$c" backend-app)
  jq -e --arg proof "$PROOF" '
    .data["secret/data/changing-locks/migration"] == ["deny"] and
    .data["secret/data/changing-locks/static/customer-api"] == ["deny"] and
    .data[$proof] == ["deny"]' <<<"$out" >/dev/null
  out=$(caps "$c" migration-controller)
  jq -e --arg proof "$PROOF" '
    (.data["secret/data/changing-locks/migration"] | sort) == ["create","read","update"] and
    .data["secret/data/changing-locks/static/customer-api"] == ["deny"] and
    .data[$proof] == ["read"]' <<<"$out" >/dev/null
  out=$(caps "$c" airlock-attestor)
  jq -e --arg proof "$PROOF" '
    .data["secret/data/changing-locks/migration"] == ["deny"] and
    .data["secret/data/changing-locks/static/customer-api"] == ["deny"] and
    .data[$proof] == ["create"]' <<<"$out" >/dev/null
}

verify_cluster oss "Vault OSS"
verify_cluster ent "Vault Enterprise app-production/"

echo "PASS: Application tokens cannot write control state or evidence; controllers and create-only attestors are isolated."
