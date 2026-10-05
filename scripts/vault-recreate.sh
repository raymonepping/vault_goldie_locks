#!/usr/bin/env bash
# scripts/vault-recreate.sh oss|ent — recreate one node, keeping its volumes.
# It starts on the seal agent's current token (vault-server.sh prefers the
# sink): the way to move a node off a revoked or a bootstrap seal token.
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
c=${1:-}
case "$c" in
oss | ent) ;;
*) echo "Usage: make vault-recreate NODE=oss|ent" >&2; exit 64 ;;
esac
node=$(vault_node_of "$c")
ensure_seal_token_volumes
"$GOLD_ROOT/scripts/compose.sh" "$c" up -d --force-recreate "$node"
"$GOLD_ROOT/scripts/vault-wait.sh" "$node" active
"$GOLD_ROOT/scripts/vault-status.sh"
