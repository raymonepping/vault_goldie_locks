#!/usr/bin/env bash
# scripts/agents-status.sh — every machine identity end to end: rotator health
# and whether its own credential still works, each secret-id's expiry and last
# rotation, and on the seal plane the agent's health and token TTL. Read-only.
# Exit 1 when anything in a chain is broken.
set -uo pipefail
# shellcheck source=scripts/names.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/names.sh"
failed=0
state() { podman inspect "$1" --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' 2>/dev/null || echo "not created"; }
login_ok() {
  podman exec "$1" sh -c 't=$(vault write -field=token auth/approle/login role_id="$(cat /run/rotator/role-id)" secret_id="$(cat /run/rotator/secret-id)" 2>/dev/null) && VAULT_TOKEN=$t vault token revoke -self >/dev/null 2>&1 && echo ok || echo REJECTED' 2>/dev/null || echo "-"
}
APP_ROLES="backend-app migration-controller airlock-reader airlock-writer airlock-verifier airlock-attestor"

printf '%-5s %-21s %-10s %-10s %-20s %-21s %-10s %s\n' PLANE IDENTITY ROTATOR CREDENTIAL SECRET-ID-EXPIRES LAST-ROTATION AGENT TOKEN-TTL
for plane in seal oss ent; do
  rot=$(gold_container "$plane-rotator")
  roles=$APP_ROLES
  [ "$plane" = seal ] && roles="seal-oss seal-ent"
  rs=$(state "$rot")
  login=$(login_ok "$rot")
  { [ "$rs" = healthy ] && [ "$login" = ok ]; } || failed=1
  for role in $roles; do
    meta=$(podman exec "$rot" cat "/run/approle/$role/metadata.json" 2>/dev/null || echo '{}')
    as=- ttl=-
    if [ "$plane" = seal ]; then
      agent=$(gold_container "seal-agent-${role#seal-}")
      as=$(state "$agent")
      ttl=$(podman exec "$agent" sh -c 'VAULT_TOKEN=$(cat "$TOKEN_FILE" 2>/dev/null) vault token lookup -format=json 2>/dev/null' 2>/dev/null | jq -r '.data.ttl // empty' 2>/dev/null)
      if [ -n "$ttl" ]; then ttl="$((ttl / 60))m"; else ttl=REJECTED; failed=1; fi
    fi
    exp=$(jq -r '.expiration_time // "-"' <<<"$meta" | cut -c1-19)
    [ "$exp" = - ] && failed=1
    printf '%-5s %-21s %-10s %-10s %-20s %-21s %-10s %s\n' "$plane" "$role" "$rs" "$login" \
      "$exp" "$(jq -r '.last_rotation_utc // "-"' <<<"$meta")" "$as" "$ttl"
  done
done
echo
"$(dirname -- "$0")/seal-token-status.sh" || failed=1
exit "$failed"
