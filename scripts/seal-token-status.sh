#!/usr/bin/env bash
# scripts/seal-token-status.sh [oss|ent …] — is the Transit seal token each
# RUNNING node process holds still accepted by vault-s, and where did it come
# from? A node whose token was revoked keeps running but cannot restart
# unsealed, so this is the check that catches it before the next restart.
# Read-only. Exit 1 when any node's token is rejected.
set -uo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
set +e

# PID 1 is the vault server; its environment holds the token it started with.
held_src='tr "\0" "\n" </proc/1/environ | sed -n "s/^VAULT_TOKEN=//p"'
# Compare hashes (never print a token); strip newlines, which differ between
# the environment and the files.
h() { tr -d '\r\n' | shasum -a 256 | cut -c1-16; }
empty_hash=$(printf '' | h)
rc=0
for c in ${*:-oss ent}; do
  node=$(vault_node_of "$c")
  ctr=$(vault_container "$node")
  if [ "$(gold_container_state "$ctr")" != running ]; then
    echo "$node: not running"
    rc=1
    continue
  fi
  held_hash=$(podman exec "$ctr" sh -c "$held_src" | h)
  sink_hash=$(podman exec "$ctr" cat /run/secrets/seal/transit-token 2>/dev/null | h)
  boot_hash=$(h <"$GOLD_STATE/transit-token-$c" 2>/dev/null)
  source=unknown
  if [ "$held_hash" = "$sink_hash" ] && [ "$sink_hash" != "$empty_hash" ]; then
    source="seal agent sink"
  elif [ "$held_hash" = "$boot_hash" ]; then
    source="bootstrap fallback"
  elif [ "$sink_hash" != "$empty_hash" ]; then
    source="an earlier seal agent token (replaced in the sink since $node started)"
  fi
  if podman exec "$ctr" sh -c "VAULT_TOKEN=\$($held_src) VAULT_ADDR=https://vault-s:8200 VAULT_CACERT=/vault/config/tls/ca-chain.pem vault token lookup >/dev/null 2>&1"; then
    echo "$node: seal token valid (source: $source)"
    [ "$source" = "bootstrap fallback" ] && echo "           $node runs on the bootstrap token; make vault-recreate NODE=$c moves it to the seal agent's"
  else
    echo "$node: seal token REJECTED by vault-s (source: $source)."
    echo "           $node keeps running but would not unseal after a restart. Fix: make vault-recreate NODE=$c (it starts on the seal agent's fresh token)."
    rc=1
  fi
done
exit "$rc"
