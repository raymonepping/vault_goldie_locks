#!/usr/bin/env bash
# scripts/common.sh — shared, host-side helpers. Source, do not execute.
#
# Host tooling talks to the three Vault nodes on their published loopback
# ports and verifies TLS against the lab CA; nothing here uses
# -tls-skip-verify.
set -euo pipefail
umask 077
GOLD_ROOT=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
GOLD_STATE="$GOLD_ROOT/.secrets/vault"
export VAULT_CACERT="$GOLD_ROOT/vault-tls/ca-chain.pem"
unset VAULT_SKIP_VERIFY VAULT_NAMESPACE VAULT_TOKEN VAULT_TLS_SERVER_NAME

# Effective config value: .env overrides config/defaults.env.
gold_conf() {
  local name=$1 v=""
  [ -f "$GOLD_ROOT/.env" ] && v=$(grep -E "^${name}=" "$GOLD_ROOT/.env" | tail -1 | cut -d= -f2- || true)
  [ -n "$v" ] || v=$(grep -E "^${name}=" "$GOLD_ROOT/config/defaults.env" | tail -1 | cut -d= -f2- || true)
  printf '%s' "$v"
}

# The three nodes. Each is its own cluster: the name is also the compose
# stack (seal, oss, ent) and the prefix of .secrets/vault/<cluster>-init.json.
GOLD_NODES="vault-s vault-oss vault-ent"

vault_cluster_of() {
  case "$1" in
  vault-s) echo seal ;;
  vault-oss) echo oss ;;
  vault-ent) echo ent ;;
  *) echo "Unknown Vault node: $1" >&2; return 1 ;;
  esac
}

# oss|ent|seal → node name
vault_node_of() {
  case "$1" in
  seal) echo vault-s ;;
  oss) echo vault-oss ;;
  ent) echo vault-ent ;;
  *) echo "Unknown cluster: $1 (seal|oss|ent)" >&2; return 1 ;;
  esac
}

# shellcheck source=scripts/names.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/names.sh"
vault_container() { gold_container "$1"; }

# Point VAULT_ADDR at one node's published port. The certificate carries
# "localhost" and 127.0.0.1 as SANs, so no server-name override is needed.
vault_node() {
  local port
  case "$1" in
  vault-s) port=$(gold_conf GOLD_PORT_VAULT_S) ;;
  vault-oss) port=$(gold_conf GOLD_PORT_VAULT_OSS) ;;
  vault-ent) port=$(gold_conf GOLD_PORT_VAULT_ENT) ;;
  *) echo "Unknown Vault node: $1" >&2; return 1 ;;
  esac
  VAULT_ADDR="https://127.0.0.1:$port"
  export VAULT_ADDR
}

# `vault status` exits 2 when sealed; that is still a valid answer.
vault_json() {
  local code=0
  vault status -format=json || code=$?
  [ "$code" -eq 0 ] || [ "$code" -eq 2 ]
}

# vault_wait reachable|unsealed|active [attempts]
vault_wait() {
  local mode=$1 max=${2:-60} attempt state
  for ((attempt = 0; attempt < max; attempt++)); do
    if state=$(vault_json 2>/dev/null); then
      case "$mode" in
      reachable) return 0 ;;
      unsealed) jq -e '.initialized and (.sealed | not)' <<<"$state" >/dev/null && return 0 ;;
      # Unsealed is not active: right after unseal there is a short window
      # with no leader. sys/leader is unauthenticated.
      active) jq -e '.initialized and (.sealed | not)' <<<"$state" >/dev/null &&
        curl -sf --cacert "$VAULT_CACERT" "$VAULT_ADDR/v1/sys/leader" | jq -e '.is_self' >/dev/null && return 0 ;;
      esac
    fi
    sleep 2
  done
  echo "Timed out waiting for $VAULT_ADDR ($mode)." >&2
  return 1
}

# Read one field from .secrets/vault/<cluster>-init.json without echoing it.
vault_init_field() {
  jq -er "$2" "$GOLD_STATE/$1-init.json"
}

# Lab shortcut: host tooling uses the root token kept in the init file.
# Production keeps neither the root token nor the unseal key on disk.
vault_root() {
  VAULT_TOKEN=$(vault_init_field "$1" '.root_token')
  export VAULT_TOKEN
}

gold_container_state() {
  podman container inspect "$1" --format '{{.State.Status}}' 2>/dev/null || echo "not created"
}

# The seal agents' sinks are volumes of the seal stack that compose/oss and
# compose/ent mount as external. On fresh volumes a node can start before its
# agent exists, so the volumes are created here, labelled the way compose
# labels its own (otherwise compose refuses to adopt them later).
ensure_seal_token_volumes() {
  local c
  for c in oss ent; do
    podman volume exists "gold-seal_seal-token-$c" ||
      podman volume create --label com.docker.compose.project=gold-seal \
        --label "com.docker.compose.volume=seal-token-$c" "gold-seal_seal-token-$c" >/dev/null
  done
}
