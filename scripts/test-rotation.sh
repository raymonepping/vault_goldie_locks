#!/usr/bin/env bash
# scripts/test-rotation.sh — prove every machine identity (the app's twelve
# AppRoles, the three rotators, the two seal tokens) heals credential failures
# without a human, or with exactly the one make target `make doctor` names.
# Changes state: it revokes and destroys credentials on purpose. Every case
# ends with the application working again through the UI's own API.
set -uo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
set +e
cd "$GOLD_ROOT"
pass=0 fail=0
ok() { printf '  \033[32mok\033[0m    %s\n' "$*"; pass=$((pass + 1)); }
bad() { printf '  \033[31mFAIL\033[0m  %s\n' "$*"; fail=$((fail + 1)); }
# wait_for <seconds> <description> <command…>: poll every 5s until it succeeds.
wait_for() {
  local max=$1 d=$2 t=0
  shift 2
  until "$@" >/dev/null 2>&1; do
    t=$((t + 5))
    [ "$t" -ge "$max" ] && { bad "$d (not within ${max}s)"; return 1; }
    sleep 5
  done
  ok "$d (${t}s)"
}

web="http://127.0.0.1:$(gold_conf GOLD_PORT_WEB)"
# The app works = it can create (Transit-encrypt + insert through its pool)
# and delete a record.
app_works() {
  local id
  id=$(curl -sf -X POST "$web/api/items" -H 'content-type: application/json' \
    --data '{"name":"rotation-test","value":"rotation-probe"}' | jq -er .id) || return 1
  curl -sf -X DELETE "$web/api/items/$id" >/dev/null
}
airlock_works() {
  curl -sf -X POST "$web/api/airlock/push" -H 'content-type: application/json' \
    --data '{"direction":"to-enterprise","history":"all"}' | jq -e '.verified and .proofStored'
}
accessor_of() { podman exec "$(gold_container "$1-rotator")" cat "/run/approle/$2/metadata.json" | jq -r .secret_id_accessor; }
accessor_dead() { ! vault write "auth/approle/role/$1/secret-id-accessor/lookup" secret_id_accessor="$2" >/dev/null 2>&1; }
# Revoke every token the backend holds for a role (approle tokens carry
# meta.role_name). Never prints a token; works on accessors only.
revoke_role_tokens() {
  local a n=0
  for a in $(vault list -format=json auth/token/accessors | jq -r '.[]'); do
    if [ "$(vault token lookup -format=json -accessor "$a" 2>/dev/null | jq -r '.data.meta.role_name // empty')" = "$1" ]; then
      vault token revoke -accessor "$a" >/dev/null && n=$((n + 1))
    fi
  done
  echo "$n"
}
rotator_login() { podman exec "$(gold_container "$1-rotator")" sh -c 't=$(vault write -field=token auth/approle/login role_id="$(cat /run/rotator/role-id)" secret_id="$(cat /run/rotator/secret-id)" 2>/dev/null) && VAULT_TOKEN=$t vault token revoke -self >/dev/null 2>&1'; }

vault_node vault-oss
vault_root oss
app_works && ok "baseline: the app creates and deletes records" || bad "baseline: the app creates and deletes records"

echo
echo "1. make rotate-now CLUSTER=oss ROLE=backend-app"
old=$(accessor_of oss backend-app)
./scripts/rotate-now.sh oss backend-app >/dev/null
new_secret() { [ "$(accessor_of "$1" "$2")" != "$3" ]; }
wait_for 30 "the rotator issues a new secret-id" new_secret oss backend-app "$old"
accessor_dead backend-app "$old" && ok "the replaced secret-id is destroyed in Vault" || bad "the replaced secret-id is destroyed in Vault"
app_works && ok "the app keeps working on the token it has" || bad "the app keeps working"

echo
echo "2. Worst case: backend-app's secret-id destroyed AND every backend-app token revoked"
old=$(accessor_of oss backend-app)
vault write auth/approle/role/backend-app/secret-id-accessor/destroy secret_id_accessor="$old" >/dev/null
n=$(revoke_role_tokens backend-app)
[ "$n" -gt 0 ] && ok "revoked $n backend-app token(s) — and with them the backend's database lease" || bad "found a backend-app token to revoke"
r0=$(podman inspect gold-backend --format '{{.RestartCount}}')
wait_for 120 "the rotator notices Vault no longer knows the secret-id and issues a new one" new_secret oss backend-app "$old"
wait_for 120 "the backend logs in again with it and rebuilds its pool, no human involved" app_works
[ "$(podman inspect gold-backend --format '{{.RestartCount}}')" = "$r0" ] && ok "the backend was not restarted" || bad "the backend was not restarted"

echo
echo "3. An AirLock identity's secret-id destroyed (oss airlock-reader)"
old=$(accessor_of oss airlock-reader)
vault write auth/approle/role/airlock-reader/secret-id-accessor/destroy secret_id_accessor="$old" >/dev/null
wait_for 120 "the rotator re-issues it" new_secret oss airlock-reader "$old"
wait_for 60 "the next AirLock run logs in with it and verifies" airlock_works

echo
echo "4. A rotator's own credential is destroyed (gold-ent_rotator)"
unset VAULT_TOKEN
vault_node vault-ent
vault_root ent
export VAULT_NAMESPACE=$(gold_conf GOLD_ENT_NAMESPACE)
rot_acc=$(vault write -field=secret_id_accessor auth/approle/role/goldie-rotator/secret-id/lookup \
  secret_id="$(cat .secrets/vault/rotator-ent/secret-id)")
vault write auth/approle/role/goldie-rotator/secret-id-accessor/destroy secret_id_accessor="$rot_acc" >/dev/null
unset VAULT_NAMESPACE
app_works && ok "the app keeps working (no rotator is in its request path)" || bad "the app keeps working"
# Capture first: doctor exits 1 when it finds a problem, and under pipefail
# `doctor | grep -q` would then fail even when grep matches.
doc=$(./scripts/doctor.sh 2>/dev/null)
grep -q "$(gold_container ent-rotator)'s own credential is rejected" <<<"$doc" && ok "make doctor names it and the fix" || bad "make doctor names it"
./scripts/agents-recover.sh >/dev/null 2>&1
wait_for 30 "make agents-recover re-issues it and the rotator logs in" rotator_login ent
old=$(accessor_of ent backend-app)
./scripts/rotate-now.sh ent backend-app >/dev/null
wait_for 30 "the rotator can rotate again" new_secret ent backend-app "$old"
unset VAULT_TOKEN

echo
echo "5. The seal token vault-ent is running on is revoked (on vault-s)"
seal_agent_ok() { podman exec "$(gold_container seal-agent-ent)" sh -c 'VAULT_TOKEN=$(cat "$TOKEN_FILE" 2>/dev/null) vault token lookup >/dev/null 2>&1'; }
ent_serves() { curl -sf --cacert "$VAULT_CACERT" "https://127.0.0.1:$(gold_conf GOLD_PORT_VAULT_ENT)/v1/sys/health" | jq -e '.sealed == false' >/dev/null; }
# The accessor of the token vault-ent's process holds, looked up from inside
# vault-ent so the token itself never leaves the container.
held_acc=$(podman exec "$(gold_container vault-ent)" sh -c 'VAULT_TOKEN=$(tr "\0" "\n" </proc/1/environ | sed -n "s/^VAULT_TOKEN=//p") VAULT_ADDR=https://vault-s:8200 VAULT_CACERT=/vault/config/tls/ca-chain.pem vault token lookup -format=json' | jq -r .data.accessor)
vault_node vault-s
vault_root seal
vault token revoke -accessor "$held_acc" >/dev/null
unset VAULT_TOKEN
ent_serves && ok "vault-ent keeps serving (the seal token is only needed to unseal)" || bad "vault-ent keeps serving"
./scripts/seal-token-status.sh ent >/dev/null 2>&1 && bad "seal-token-status flags the revoked token" || ok "seal-token-status flags the revoked token"
doc=$(./scripts/doctor.sh 2>/dev/null)
grep -q "vault-ent's seal token REJECTED" <<<"$doc" && ok "make doctor names it and the fix" || bad "make doctor names it"
wait_for 180 "the seal agent re-authenticates and holds a fresh token" seal_agent_ok
./scripts/vault-recreate.sh ent >/dev/null 2>&1
vault_node vault-ent
vault_wait active 60 >/dev/null 2>&1 && ok "make vault-recreate NODE=ent: vault-ent unseals with the agent's fresh token" || bad "vault-ent unseals after recreate"
# Capture first: `podman logs | grep -q` fails under pipefail (SIGPIPE).
vlog=$(podman logs "$(gold_container vault-ent)" 2>&1)
grep -q 'seal token: seal agent sink' <<<"$vlog" && ok "vault-ent started on the seal agent's token, not the fallback" || bad "vault-ent started on the seal agent's token"
./scripts/seal-token-status.sh ent >/dev/null 2>&1 && ok "seal-token-status is clean again" || bad "seal-token-status is clean again"
wait_for 60 "the app works again" app_works
wait_for 60 "AirLock reaches Enterprise again" airlock_works

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
