#!/usr/bin/env bash
# scripts/rotator-bootstrap.sh [seal|oss|ent …] — deliver each rotator's own
# credential (default: all three), mode 0600:
#
#   seal  .secrets/vault/rotator-seal/  role seal-rotator on vault-s
#   oss   .secrets/vault/rotator-oss/   role goldie-rotator on vault-oss
#   ent   .secrets/vault/rotator-ent/   role goldie-rotator on vault-ent, app-production/
#
# These are the only machine credentials a human (or this script, with the
# lab root token) hands over. Everything else — the six application roles'
# and the two seal roles' role-ids, their expiring secret-ids, the seal tokens
# — is issued and rotated by machines. Idempotent: keeps a secret-id Vault
# still accepts.
set -euo pipefail
umask 077
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"

# deliver <cluster> <role>
deliver() {
  local c=$1 role=$2 dir="$GOLD_STATE/rotator-$1" out
  vault_node "$(vault_node_of "$c")"
  vault_root "$c"
  if [ "$c" = ent ]; then export VAULT_NAMESPACE=$(gold_conf GOLD_ENT_NAMESPACE); else unset VAULT_NAMESPACE; fi
  vault read "auth/approle/role/$role" >/dev/null 2>&1 || {
    echo "rotator-bootstrap: role $role does not exist on vault-$c yet — run make tf-all first" >&2
    exit 1
  }
  mkdir -p "$dir"
  chmod 700 "$dir"
  # Write in place: the directory is bind-mounted into the rotator.
  vault read -field=role_id "auth/approle/role/$role/role-id" >"$dir/role-id.tmp"
  cat "$dir/role-id.tmp" >"$dir/role-id"
  rm -f "$dir/role-id.tmp"
  if [ -s "$dir/secret-id" ] &&
    out=$(vault write -format=json "auth/approle/role/$role/secret-id/lookup" secret_id="$(cat "$dir/secret-id")" 2>/dev/null) &&
    jq -e '.data.secret_id_accessor' <<<"$out" >/dev/null 2>&1; then
    echo "rotator-bootstrap: $c/$role secret-id is still valid — kept"
  else
    vault write -field=secret_id -f "auth/approle/role/$role/secret-id" metadata=consumer="$(gold_container "$c-rotator")" >"$dir/secret-id.tmp"
    cat "$dir/secret-id.tmp" >"$dir/secret-id"
    rm -f "$dir/secret-id.tmp"
    echo "rotator-bootstrap: $c/$role secret-id issued (${dir#"$GOLD_ROOT"/})"
  fi
  unset VAULT_TOKEN VAULT_NAMESPACE
}

planes=${*:-seal oss ent}
for plane in $planes; do
  case "$plane" in
  seal) deliver seal seal-rotator ;;
  oss | ent) deliver "$plane" goldie-rotator ;;
  *) echo "rotator-bootstrap: unknown plane '$plane' (seal|oss|ent)" >&2; exit 64 ;;
  esac
done
# A running rotator reads its credentials at every pass; nothing to restart.
