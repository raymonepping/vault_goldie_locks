#!/usr/bin/env bash
# scripts/vault-bootstrap.sh — bring vault-s, vault-oss and vault-ent into
# existence. Host-side and idempotent: safe to re-run at any time.
#
# Creates only what the nodes need to exist: init, unseal, on vault-s the
# Transit engine, the keys autounseal-oss and autounseal-ent, their policies
# and one fallback token per node, and an audit device on each node.
# Namespaces, mounts, auth methods and policies are Terraform's job.
#
# "The init file exists" is not "Vault is initialized": after a lost volume
# that is exactly wrong. Every node is checked on both sides and the two
# mismatches stop the script instead of guessing.
set -euo pipefail
umask 077
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
cd "$GOLD_ROOT"

for tool in vault jq podman openssl curl; do
  command -v "$tool" >/dev/null || { echo "Missing command: $tool" >&2; exit 127; }
done
openssl verify -CAfile vault-tls/ca-chain.pem vault-tls/vault.crt >/dev/null 2>&1 || {
  echo "vault-tls/vault.crt does not verify against vault-tls/ca-chain.pem — run make gen-certs" >&2
  exit 1
}
[ -s "$GOLD_STATE/license.hclic" ] || {
  echo "No Vault Enterprise licence (.secrets/vault/license.hclic) — run make license" >&2
  exit 1
}
mkdir -p "$GOLD_STATE"
chmod 700 .secrets "$GOLD_STATE"

# Serialize: a second concurrent run could lose the init output.
mkdir "$GOLD_STATE/bootstrap.lock" 2>/dev/null || {
  echo "Bootstrap lock exists (.secrets/vault/bootstrap.lock). Check for a running bootstrap before removing it." >&2
  exit 1
}
trap 'rmdir "$GOLD_STATE/bootstrap.lock"' EXIT

log() { echo "[bootstrap] $*"; }
compose() { "$GOLD_ROOT/scripts/compose.sh" "$@"; }

# initialize <cluster> <vault operator init args…> against the current VAULT_ADDR.
#   init file | storage        | action
#   absent    | uninitialized  | initialize
#   present   | initialized    | continue
#   present   | uninitialized  | stop
#   absent    | initialized    | stop
initialize() {
  local cluster=$1 state tmp file="$GOLD_STATE/$1-init.json"
  shift
  state=$(vault_json)
  if jq -e '.initialized' <<<"$state" >/dev/null; then
    [ -s "$file" ] || {
      echo "$cluster is initialized but its credentials (${file#"$GOLD_ROOT"/}) are missing. Restore them from a backup; refusing to continue." >&2
      return 1
    }
    log "$cluster: already initialized"
  else
    [ ! -e "$file" ] || {
      echo "$cluster has saved credentials (${file#"$GOLD_ROOT"/}) but no initialized storage: the volume was lost or replaced. Restore the volume, or move the file to .secrets/legacy/ to start over; refusing to guess." >&2
      return 1
    }
    tmp=$(mktemp "$GOLD_STATE/$cluster-init.pending.XXXXXX")
    vault operator init -format=json "$@" >"$tmp"
    jq -e '.root_token' "$tmp" >/dev/null
    mv "$tmp" "$file"
    log "$cluster: initialized; credentials saved to ${file#"$GOLD_ROOT"/} (mode 0600)"
  fi
}

enable_audit() {
  if ! vault audit list -format=json 2>/dev/null | jq -e 'has("file/")' >/dev/null; then
    vault audit enable file file_path=/vault/audit/vault-audit.log mode=0600 >/dev/null
    log "$1: audit device enabled"
  fi
}

"$GOLD_ROOT/scripts/network.sh"

# ── vault-s ──────────────────────────────────────────────────────────────────
log "starting vault-s"
compose seal up -d vault-s
vault_node vault-s
vault_wait reachable
initialize seal -key-shares=1 -key-threshold=1
if vault_json | jq -e '.sealed' >/dev/null; then
  key=$(vault_init_field seal '.unseal_keys_b64[0]')
  vault operator unseal "$key" >/dev/null
  unset key
  log "seal: unsealed"
fi
vault_wait active
vault_root seal
if ! vault secrets list -format=json | jq -e 'has("transit/")' >/dev/null; then
  vault secrets enable transit >/dev/null
  log "seal: transit engine enabled"
fi
enable_audit seal

# One key, one policy and one fallback token per cluster (decision D7).
replaced=" "
for c in oss ent; do
  vault read "transit/keys/autounseal-$c" >/dev/null 2>&1 || {
    vault write -f "transit/keys/autounseal-$c" >/dev/null
    log "seal: transit key 'autounseal-$c' created"
  }
  vault policy write "autounseal-$c" "vault/policies/autounseal-$c.hcl" >/dev/null

  # Fallback seal token: periodic and orphan, so it lives as long as the node's
  # seal (or seal-up) keeps renewing it. Replaced only when Vault rejects it.
  file="$GOLD_STATE/transit-token-$c"
  if ! { [ -s "$file" ] && VAULT_TOKEN="$(cat "$file")" vault token lookup >/dev/null 2>&1; }; then
    tmp=$(mktemp "$GOLD_STATE/transit-token-$c.pending.XXXXXX")
    vault token create -orphan -policy="autounseal-$c" -period=720h \
      -display-name="gold-auto-unseal-$c" -field=token >"$tmp"
    test -s "$tmp"
    # Write in place (not mv): the file is bind-mounted into the node and a
    # rename would leave an existing mount on the old inode.
    cat "$tmp" >"$file"
    rm -f "$tmp"
    replaced="$replaced$c "
    log "seal: new fallback transit token for vault-$c issued"
  fi
done
unset VAULT_TOKEN

# ── vault-oss, vault-ent ─────────────────────────────────────────────────────
# The seal token is read once at process start, so a node is recreated when
# its token was replaced. Named volumes are retained.
ensure_seal_token_volumes
for c in oss ent; do
  node=$(vault_node_of "$c")
  log "starting $node"
  if [[ "$replaced" == *" $c "* ]]; then
    compose "$c" up -d --force-recreate "$node"
  else
    compose "$c" up -d "$node"
  fi
  vault_node "$node"
  vault_wait reachable
  initialize "$c" -recovery-shares=1 -recovery-threshold=1
  vault_wait active
  log "$c: $node unsealed and active"
  vault_root "$c"
  enable_audit "$c"
  unset VAULT_TOKEN
done

"$GOLD_ROOT/scripts/vault-status.sh" || true
echo 'Ready. Back up .secrets/vault/ together with the three Raft volumes: one is useless without the other.'
