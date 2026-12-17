#!/usr/bin/env bash
# scripts/verify.sh [section…] — end-to-end checks. Read-only apart from
# short-lived credentials and probe records it creates and removes itself.
# Never prints a token, secret-id or password.
# Sections: vault database identity app (default: all).
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
cd "$GOLD_ROOT"

pass=0
fail=0
ok() { printf '  \033[32m✓\033[0m %s\n' "$*"; pass=$((pass + 1)); }
bad() { printf '  \033[31m✗\033[0m %s\n' "$*"; fail=$((fail + 1)); }
check() { local msg=$1; shift; if "$@" >/dev/null 2>&1; then ok "$msg"; else bad "$msg"; fi; }
# A container started seconds ago reports "starting" until its first check
# passes; give it up to 30s before calling it unhealthy.
healthy() {
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ "$(podman container inspect "$1" --format '{{.State.Health.Status}}' 2>/dev/null)" = healthy ] && return 0
    sleep 3
  done
  return 1
}
NS=$(gold_conf GOLD_ENT_NAMESPACE)

section_vault() {
  echo "vault"
  local s c node
  check "certificate chain verifies" openssl verify -CAfile vault-tls/ca-chain.pem vault-tls/vault.crt
  for node in $GOLD_NODES; do check "$(vault_container "$node") healthy" healthy "$(vault_container "$node")"; done

  vault_node vault-s
  s=$(vault_json 2>/dev/null || echo '{}')
  check "vault-s initialized and unsealed" jq -e '.initialized and (.sealed | not)' <<<"$s"
  check "vault-s seal type is shamir" jq -e '.type == "shamir"' <<<"$s"
  vault_root seal
  check "vault-s audit device enabled" bash -c 'vault audit list -format=json | jq -e "has(\"file/\")"'
  for c in oss ent; do
    check "vault-s transit key autounseal-$c exists" vault read "transit/keys/autounseal-$c"
  done
  unset VAULT_TOKEN

  for c in oss ent; do
    node=$(vault_node_of "$c")
    vault_node "$node"
    s=$(vault_json 2>/dev/null || echo '{}')
    check "$node initialized and unsealed" jq -e '.initialized and (.sealed | not)' <<<"$s"
    check "$node seal type is transit (auto-unseal via vault-s)" jq -e '.type == "transit"' <<<"$s"
    check "$node is the active node" bash -c 'curl -sf --cacert "$VAULT_CACERT" "$VAULT_ADDR/v1/sys/leader" | jq -e .is_self'
    vault_root "$c"
    check "$node audit device enabled" bash -c 'vault audit list -format=json | jq -e "has(\"file/\")"'
    unset VAULT_TOKEN
  done
  vault_node vault-oss
  check "vault-oss runs Vault Community (no +ent in its version)" bash -c 'vault status -format=json | jq -e ".version | test(\"ent\") | not"'
  vault_node vault-ent
  check "vault-ent runs Vault Enterprise" bash -c 'vault status -format=json | jq -e ".version | test(\"ent\")"'
  vault_root ent
  check "vault-ent has a licence (sys/license/status)" bash -c 'vault read -format=json sys/license/status | jq -e ".data.autoloaded.license_id | length > 0"'
  unset VAULT_TOKEN
}

# pg_login <user> <password> [sql] — log in the way the Vaults and the backend
# do: over the network address. The image's pg_hba.conf trusts the socket and
# 127.0.0.1, so a login there accepts any password and proves nothing.
pg_login() {
  podman exec -e PGPASSWORD="$2" gold-postgres \
    psql -h postgres -U "$1" -d "$(gold_conf GOLD_DB_NAME)" -tAc "${3:-SELECT 1}"
}
pg_role_gone() {
  [ "$(podman exec gold-postgres psql -U postgres -tAc "SELECT count(*) FROM pg_roles WHERE rolname = '$1'")" = 0 ]
}

section_database() {
  echo "database"
  local c upper creds user pw lease mgmt mgmt_pw holder
  check "gold-postgres healthy" healthy gold-postgres
  for c in oss ent; do
    vault_node "$(vault_node_of "$c")"
    vault_root "$c"
    if [ "$c" = ent ]; then export VAULT_NAMESPACE=$NS; else unset VAULT_NAMESPACE; fi
    upper=$(tr '[:lower:]' '[:upper:]' <<<"$c")
    mgmt=$(gold_conf "GOLD_DB_MGMT_USER_$upper")
    check "vault-$c: $mgmt is not a superuser" bash -c "[ \"\$(podman exec gold-postgres psql -U postgres -tAc \"SELECT rolsuper FROM pg_roles WHERE rolname = '$mgmt'\")\" = f ]"
    if ! creds=$(vault read -format=json database/creds/backend-app 2>/dev/null); then
      bad "vault-$c issues a backend-app credential"
      unset VAULT_TOKEN VAULT_NAMESPACE
      continue
    fi
    ok "vault-$c issues a backend-app credential"
    user=$(jq -r .data.username <<<"$creds")
    pw=$(jq -r .data.password <<<"$creds")
    lease=$(jq -r .lease_id <<<"$creds")
    [ "$c" = ent ] && check "vault-ent usernames carry the v-ent- template" bash -c "[[ '$user' == v-ent-* ]]"
    check "vault-$c credential can read and write demo_items" pg_login "$user" "$pw" "BEGIN; INSERT INTO demo_items (name) VALUES ('verify-probe'); DELETE FROM demo_items WHERE name = 'verify-probe'; COMMIT;"
    # Hold a session open: revocation must end it, not fail on it.
    podman exec -d -e PGPASSWORD="$pw" gold-postgres psql -h postgres -U "$user" -d "$(gold_conf GOLD_DB_NAME)" -c "SELECT pg_sleep(60)" >/dev/null
    sleep 1
    holder=$(podman exec gold-postgres psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE usename = '$user'")
    check "vault-$c revokes the lease while the role still has a session ($holder open)" vault lease revoke "$lease"
    check "vault-$c: the revoked credential no longer logs in" bash -c "! podman exec -e PGPASSWORD='$pw' gold-postgres psql -h postgres -U '$user' -d '$(gold_conf GOLD_DB_NAME)' -tAc 'SELECT 1'"
    check "vault-$c: the revoked role is dropped" pg_role_gone "$user"
    mgmt_pw=$(grep -E "^VAULT_${upper}_MGMT_PASSWORD=" .secrets/postgres/postgres.env | cut -d= -f2-)
    check "vault-$c: the initial $mgmt password is refused (root rotated: only Vault knows it)" bash -c "! podman exec -e PGPASSWORD='$mgmt_pw' gold-postgres psql -h postgres -U '$mgmt' -d '$(gold_conf GOLD_DB_NAME)' -tAc 'SELECT 1'"
    unset VAULT_TOKEN VAULT_NAMESPACE
  done
}

APP_ROLES="backend-app migration-controller airlock-reader airlock-writer airlock-verifier airlock-attestor"

# rotator_can <cluster|seal> <path> — what the rotator's own token may do on a
# path, asked inside its container (its AppRole is bound to gold-internal).
rotator_caps() {
  podman exec "$1" sh -c 't=$(vault write -field=token auth/approle/login role_id="$(cat /run/rotator/role-id)" secret_id="$(cat /run/rotator/secret-id)") || exit 1
    VAULT_TOKEN=$t vault token capabilities '"$2"'; rc=$?; VAULT_TOKEN=$t vault token revoke -self >/dev/null 2>&1; exit $rc'
}

# secret_id_life <container> <role> → days|hours the current secret-id lives,
# as Vault reports it (expiration - creation), looked up with the rotator's
# own token inside its container.
secret_id_life_s() {
  podman exec "$1" sh -c 't=$(vault write -field=token auth/approle/login role_id="$(cat /run/rotator/role-id)" secret_id="$(cat /run/rotator/secret-id)") || exit 1
    VAULT_TOKEN=$t vault write -format=json auth/approle/role/'"$2"'/secret-id/lookup secret_id="$(cat /run/approle/'"$2"'/secret-id)"; rc=$?
    VAULT_TOKEN=$t vault token revoke -self >/dev/null 2>&1; exit $rc' 2>/dev/null |
    jq -r '((.data.expiration_time | sub("\\.[0-9]+Z$"; "Z") | fromdate) - (.data.creation_time | sub("\\.[0-9]+Z$"; "Z") | fromdate))'
}

section_identity() {
  echo "identity"
  local c r life caps
  for c in oss ent; do
    check "$(gold_container "$c-rotator") healthy" healthy "$(gold_container "$c-rotator")"
    for r in $APP_ROLES; do
      life=$(secret_id_life_s "$(gold_container "$c-rotator")" "$r" || echo 0)
      if [ "${life:-0}" -ge 82800 ] && [ "${life:-0}" -le 86400 ]; then
        ok "$c/$r: Vault accepts the secret-id on disk (lives $((life / 3600))h)"
      else
        bad "$c/$r: Vault accepts the secret-id on disk, ~24h life (got ${life:-?}s)"
      fi
    done
    caps=$(rotator_caps "$(gold_container "$c-rotator")" database/creds/backend-app 2>/dev/null || echo error)
    check "$c rotator cannot read database/creds/backend-app ($caps)" test "$caps" = deny
    caps=$(rotator_caps "$(gold_container "$c-rotator")" secret/data/changing-locks/static/customer-api 2>/dev/null || echo error)
    check "$c rotator cannot read static KV ($caps)" test "$caps" = deny
  done
  # Seal plane (prompt 05.01).
  local st
  check "$(gold_container seal-rotator) healthy" healthy "$(gold_container seal-rotator)"
  for c in oss ent; do
    check "$(gold_container "seal-agent-$c") healthy" healthy "$(gold_container "seal-agent-$c")"
    life=$(secret_id_life_s "$(gold_container seal-rotator)" "seal-$c" || echo 0)
    if [ "${life:-0}" -ge $((89 * 86400)) ]; then
      ok "seal-$c secret-id lives $((life / 86400)) days (vault-s approle tune holds)"
    else
      bad "seal-$c secret-id lives ≥ 89 days (got $((${life:-0} / 86400)))"
    fi
    st=$("$GOLD_ROOT/scripts/seal-token-status.sh" "$c" 2>/dev/null || true)
    if grep -q "valid (source: seal agent sink)" <<<"$st"; then ok "vault-$c runs on its seal agent's token, and vault-s accepts it"; else bad "vault-$c runs on its seal agent's token ($(head -1 <<<"$st"))"; fi
  done
  caps=$(rotator_caps "$(gold_container seal-rotator)" transit/decrypt/autounseal-oss 2>/dev/null || echo error)
  check "seal rotator cannot use the Transit seal keys ($caps)" test "$caps" = deny

  # The backend sees only its two roles per cluster, AirLock only its four.
  local mounts
  mounts=$(podman inspect gold-backend --format '{{range .Mounts}}{{.Destination}} {{end}}' 2>/dev/null)
  check "backend mounts no AirLock AppRole credentials" bash -c "! grep -q '/run/approle/[a-z]*/airlock-' <<<'$mounts'"
  mounts=$(podman inspect gold-airlock --format '{{range .Mounts}}{{.Destination}} {{end}}' 2>/dev/null)
  check "AirLock mounts no backend-app or controller credentials" bash -c "! grep -qE 'backend-app|migration-controller' <<<'$mounts'"
}

section_app() {
  echo "app"
  local c web out
  web="http://127.0.0.1:$(gold_conf GOLD_PORT_WEB)"
  for c in gold-airlock gold-backend gold-frontend; do check "$c healthy" healthy "$c"; done
  check "only the frontend publishes a host port" bash -c "[ -z \"\$(podman port gold-backend; podman port gold-airlock)\" ]"
  check "the UI is served with a same-origin CSP" bash -c "curl -sfI '$web/' | grep -qi \"content-security-policy: default-src 'self'\""
  if out=$(./scripts/verify-airlock-policies.sh 2>&1); then ok "AppRole policy separation on both clusters"; else bad "AppRole policy separation: $(tail -1 <<<"$out")"; fi
  if out=$(./scripts/verify-app.sh 2>&1); then ok "CRUD, Transit envelope, pool rotation + lease revocation, in-process TLS reload"; else bad "verify-app: $(tail -1 <<<"$out")"; fi
  # verify-airlock checks an idempotent re-run. On a fresh stack the
  # destination is still empty: do the first transfer (it moves data and
  # writes a proof; it moves no authority).
  if [ "$(curl -sf "$web/api/airlock/inventory?direction=to-oss" | jq '.paths | length')" = 0 ]; then
    if curl -sf -X POST "$web/api/airlock/push" -H 'content-type: application/json' \
      --data '{"direction":"to-enterprise","history":"all"}' | jq -e '.verified and .proofStored' >/dev/null; then
      ok "first AirLock transfer OSS → Enterprise verified, proof stored"
    else
      bad "first AirLock transfer OSS → Enterprise"
    fi
  fi
  if out=$(./scripts/verify-airlock.sh 2>&1); then ok "AirLock: value-free inventories, idempotent all-version transfer, stored proof"; else bad "verify-airlock: $(tail -1 <<<"$out")"; fi
}

all="vault database identity app"
sections=${*:-$all}
for section in $sections; do
  if declare -F "section_$section" >/dev/null; then
    "section_$section"
  else
    echo "$section"
    echo "  (not implemented yet)"
  fi
done

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
