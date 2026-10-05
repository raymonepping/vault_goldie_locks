#!/usr/bin/env bash
# scripts/vault-login.sh oss|ent|seal — print the export line that points a
# shell's vault CLI at one node. Never prints a token.
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
c=${1:-oss}
node=$(vault_node_of "$c")
vault_node "$node"
ns=""
[ "$c" = ent ] && ns=" VAULT_NAMESPACE=$(gold_conf GOLD_ENT_NAMESPACE)"
printf 'export VAULT_ADDR=%s VAULT_CACERT=%s%s\n' "$VAULT_ADDR" "$VAULT_CACERT" "$ns"
echo "# then: vault login   (lab root token: jq -r .root_token .secrets/vault/$c-init.json)"
