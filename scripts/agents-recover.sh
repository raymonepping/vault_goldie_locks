#!/usr/bin/env bash
# scripts/agents-recover.sh — the one manual repair, for what the machines
# cannot heal themselves: a rotator whose own credential is gone. Re-delivers
# it, gives each rotator a fresh pass, and restarts any seal agent whose token
# vault-s rejects. Safe to run any time. A node holding a revoked seal token
# is reported (make vault-recreate NODE=…), never restarted from here.
set -uo pipefail
# shellcheck source=scripts/names.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/names.sh"
root=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)

for plane in seal oss ent; do
  rot=$(gold_container "$plane-rotator")
  podman container exists "$rot" || continue
  if ! podman exec "$rot" sh -c 't=$(vault write -field=token auth/approle/login role_id="$(cat /run/rotator/role-id)" secret_id="$(cat /run/rotator/secret-id)" 2>/dev/null) && VAULT_TOKEN=$t vault token revoke -self >/dev/null 2>&1'; then
    echo "agents-recover: $rot cannot log in — re-issuing its credential"
    "$root/scripts/rotator-bootstrap.sh" "$plane"
  fi
  # A restart is a fresh pass now rather than at the next interval.
  podman restart "$rot" >/dev/null && echo "agents-recover: $rot restarted (fresh pass)"
done
for agent in "$(gold_container seal-agent-oss)" "$(gold_container seal-agent-ent)"; do
  podman container exists "$agent" || continue
  if ! podman exec "$agent" sh -c 'VAULT_TOKEN=$(cat "$TOKEN_FILE" 2>/dev/null) vault token lookup >/dev/null 2>&1'; then
    echo "agents-recover: restarting $agent"
    podman restart "$agent" >/dev/null 2>&1 || podman start "$agent" >/dev/null
  fi
done
sleep 8
"$root/scripts/agents-status.sh"
