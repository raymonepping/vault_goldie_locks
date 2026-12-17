#!/usr/bin/env bash
# scripts/seal-up.sh — start the seal plane in the only order that works:
#
#   1. vault-s alone        it comes up sealed; nothing else can proceed
#   2. unseal               with the key in .secrets/vault/seal-init.json
#   3. rotator + agents     they need an unsealed vault-s; `compose up` would
#                           otherwise block on their health behind a sealed node
#   4. wait for the agents  so vault-oss and vault-ent, started next, find a
#                           fresh seal token in their sink
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
compose() { "$GOLD_ROOT/scripts/compose.sh" seal "$@"; }

"$GOLD_ROOT/scripts/network.sh"
ensure_seal_token_volumes
compose up -d vault-s
"$GOLD_ROOT/scripts/vault-unseal.sh"
vault_node vault-s
vault_wait active

# Keep the bootstrap fallback tokens alive: they are periodic, and nothing
# else renews them while the nodes run on the agents' tokens.
for c in oss ent; do
  f="$GOLD_STATE/transit-token-$c"
  [ -s "$f" ] || continue
  VAULT_TOKEN=$(cat "$f") vault token renew >/dev/null 2>&1 ||
    echo "seal-up: note — vault-$c's bootstrap fallback seal token is no longer valid (make vault-bootstrap re-issues it)"
done

if [ -s "$GOLD_STATE/rotator-seal/secret-id" ]; then
  compose up -d
  for c in oss ent; do
    n=0
    until [ "$(podman container inspect "$(gold_container "seal-agent-$c")" --format '{{.State.Health.Status}}' 2>/dev/null)" = healthy ]; do
      n=$((n + 1))
      if [ "$n" -ge 60 ]; then
        echo "seal-up: WARNING $(gold_container "seal-agent-$c") is not healthy after 120s; vault-$c will fall back to its bootstrap token (make agents-recover)" >&2
        continue 2
      fi
      sleep 2
    done
    echo "seal-up: $(gold_container "seal-agent-$c") healthy — fresh seal token in its sink"
  done
  compose rm -f volume-init # finished one-shot; a failed start keeps it, with its logs
else
  echo "seal-up: seal plane identity not set up yet (make tf-seal && make rotator-bootstrap)"
fi
