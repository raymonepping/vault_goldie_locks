#!/usr/bin/env bash
# scripts/vault-seed.sh — the application's KV *data*, create-only, exactly
# as the old provisioning scripts wrote it. Configuration (mounts, policies,
# roles) is Terraform's; this is state the application and AirLock change
# afterwards, so it is written once and never overwritten.
#
#   both   secret/changing-locks/config      (per-side environment, demo token)
#          secret/changing-locks/migration   schema v4, every authority on OSS
#   oss    secret/changing-locks/static/customer-api   three versions: the
#          non-regenerable valuables AirLock moves
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
NS=$(gold_conf GOLD_ENT_NAMESPACE)

absent() { ! vault kv get "$1" >/dev/null 2>&1; }

seed() { # cluster
  local c=$1 env active extra=() stamp
  vault_node "$(vault_node_of "$c")"
  vault_root "$c"
  if [ "$c" = ent ]; then
    export VAULT_NAMESPACE=$NS
    env=enterprise-target active=enterprise extra=(namespace="$NS")
    stamp=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  else
    unset VAULT_NAMESPACE
    env=oss-baseline active=oss
    stamp=1970-01-01T00:00:00Z
  fi

  if absent secret/changing-locks/config; then
    vault kv put secret/changing-locks/config \
      app_name=changing-locks environment="$env" active_vault="$active" "${extra[@]}" \
      transit_key=customer-data demo_service_token="$(openssl rand -hex 24)" >/dev/null
    echo "seed: $c config written"
  fi

  if [ "$c" = oss ] && absent secret/changing-locks/static/customer-api; then
    vault kv put secret/changing-locks/static/customer-api \
      api_key="$(openssl rand -hex 18)" endpoint=https://api.example.internal/v1 rotation=initial >/dev/null
    vault kv put secret/changing-locks/static/customer-api \
      api_key="$(openssl rand -hex 18)" endpoint=https://api.example.internal/v2 rotation=scheduled >/dev/null
    vault kv put secret/changing-locks/static/customer-api \
      api_key="$(openssl rand -hex 18)" endpoint=https://api.example.internal/v3 rotation=current >/dev/null
    echo "seed: oss static/customer-api written (3 versions)"
  fi

  if absent secret/changing-locks/migration; then
    vault kv put secret/changing-locks/migration \
      version=4 pki=oss database=oss transit_writes=oss kv=oss \
      oss_retired=false enterprise_client_disabled=false \
      direction=to-enterprise updated_at="$stamp" >/dev/null
    echo "seed: $c migration state v4 written"
  fi
  unset VAULT_TOKEN VAULT_NAMESPACE
}

seed oss
seed ent
echo "seed: done (create-only; existing data is never overwritten)"
