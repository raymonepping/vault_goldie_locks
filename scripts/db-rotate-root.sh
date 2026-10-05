#!/usr/bin/env bash
# scripts/db-rotate-root.sh — rotate both Vaults' own PostgreSQL credentials
# (vault_oss_mgmt, vault_ent_mgmt). Afterwards only Vault knows those
# passwords: the values in .secrets/postgres/postgres.env are dead. Safe to
# repeat: neither user is the PostgreSQL superuser.
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
for c in oss ent; do
  vault_node "$(vault_node_of "$c")"
  vault_root "$c"
  [ "$c" = ent ] && export VAULT_NAMESPACE=$(gold_conf GOLD_ENT_NAMESPACE)
  vault write -f database/rotate-root/postgresql >/dev/null
  upper=$(tr '[:lower:]' '[:upper:]' <<<"$c")
  echo "db-rotate-root: vault-$c rotated — only Vault knows $(gold_conf "GOLD_DB_MGMT_USER_$upper")'s password now"
  unset VAULT_TOKEN VAULT_NAMESPACE
done
