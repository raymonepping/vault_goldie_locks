#!/usr/bin/env bash
# scripts/tf.sh <root> <plan|apply|destroy|output> [terraform args…]
#
# The only supported way to run Terraform here. Exports the node's address,
# the CA and a token, and never echoes the token.
#
#   vault-seal  → vault-s     vault-oss → vault-oss     vault-ent → vault-ent
#
# Lab shortcut: the token is the node's root token from
# .secrets/vault/<cluster>-init.json. A production setup gives Terraform its
# own scoped, short-lived identity (vault_reference uses a tf-admin Vault Agent).
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"

root=${1:?Usage: tf.sh <root> <plan|apply|destroy|output> [args]}
action=${2:?Usage: tf.sh <root> <plan|apply|destroy|output> [args]}
shift 2
dir="$GOLD_ROOT/terraform/$root"
[ -f "$dir/main.tf" ] || { echo "tf: unknown root '$root'" >&2; exit 64; }

case "$root" in
vault-seal) cluster=seal ;;
vault-oss) cluster=oss ;;
vault-ent) cluster=ent ;;
*) echo "tf: unknown root '$root'" >&2; exit 64 ;;
esac
vault_node "$(vault_node_of "$cluster")"
vault_root "$cluster"
export VAULT_ADDR VAULT_CACERT VAULT_TOKEN

# Root-specific inputs, from local files and Podman; never from the command line.
TF_VAR_network_cidr=$(podman network inspect gold-internal --format '{{(index .Subnets 0).Subnet}}')
export TF_VAR_network_cidr
pg_env="$GOLD_ROOT/.secrets/postgres/postgres.env"
mgmt_var=""
if [ "$cluster" != seal ]; then
  [ -s "$pg_env" ] || { echo "tf: .secrets/postgres/postgres.env is missing — run make data-up first" >&2; exit 1; }
  upper=$(tr '[:lower:]' '[:upper:]' <<<"$cluster")
  mgmt_var="VAULT_${upper}_MGMT_PASSWORD"
  TF_VAR_mgmt_password=$(grep -E "^${mgmt_var}=" "$pg_env" | cut -d= -f2-)
  TF_VAR_mgmt_user=$(gold_conf "GOLD_DB_MGMT_USER_${upper}")
  TF_VAR_db_name=$(gold_conf GOLD_DB_NAME)
  export TF_VAR_mgmt_password TF_VAR_mgmt_user TF_VAR_db_name
fi
if [ "$cluster" = ent ]; then
  TF_VAR_namespace=$(gold_conf GOLD_ENT_NAMESPACE)
  export TF_VAR_namespace
fi

mkdir -p "$GOLD_ROOT/.secrets/terraform"
chmod 700 "$GOLD_ROOT/.secrets/terraform"
cd "$dir"
terraform init -input=false >/dev/null

# After `make db-rotate-root` only Vault knows the management password. When
# the connection has to be created (again), reset that password through the
# PostgreSQL superuser first and hand Terraform the new value; Vault rotates
# it away again on the next root rotation.
if [ -n "$mgmt_var" ] && [ "$action" = apply ]; then
  # Read once into a variable: `terraform state list | grep -q` fails under
  # pipefail when grep exits early.
  in_state=$(terraform state list 2>/dev/null || true)
  if ! grep -q 'vault_database_secret_backend_connection.postgresql' <<<"$in_state"; then
    newpw=$(openssl rand -hex 24)
    # From stdin: psql does not expand :'pw' inside -c.
    podman exec -i gold-postgres psql -q -v ON_ERROR_STOP=1 -U postgres -d postgres \
      -v pw="$newpw" -v u="$TF_VAR_mgmt_user" <<<"ALTER ROLE :\"u\" PASSWORD :'pw';"
    tmp=$(mktemp "$pg_env.XXXXXX")
    grep -v "^${mgmt_var}=" "$pg_env" >"$tmp"
    echo "${mgmt_var}=$newpw" >>"$tmp"
    mv "$tmp" "$pg_env"
    TF_VAR_mgmt_password=$newpw
    export TF_VAR_mgmt_password
    rm -f "$GOLD_ROOT/.secrets/postgres/root-rotated"
    echo "tf: $TF_VAR_mgmt_user password reset for the new connection (make db-rotate-root makes it Vault-only)"
  fi
fi

case "$action" in
plan) terraform plan -input=false -detailed-exitcode "$@" ;;
apply) terraform apply -input=false -auto-approve "$@" ;;
destroy) terraform destroy -input=false -auto-approve "$@" ;;
output) terraform output "$@" ;;
*) echo "tf: unknown action '$action'" >&2; exit 64 ;;
esac
