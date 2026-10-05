#!/usr/bin/env bash
# scripts/vault-up.sh — cold start: the seal plane first (vault-s unsealed,
# seal agents healthy), then vault-oss and vault-ent, which unseal themselves
# through vault-s. A node started before vault-s is unsealed exits and
# restart-loops (Vault 2.0 does not start sealed when its seal is unreachable).
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
for c in oss ent; do
  [ -s "$GOLD_STATE/transit-token-$c" ] || { echo "No seal token for vault-$c yet — run make vault-bootstrap first." >&2; exit 1; }
done
"$GOLD_ROOT/scripts/seal-up.sh"
for c in oss ent; do
  "$GOLD_ROOT/scripts/compose.sh" "$c" up -d
done
for n in vault-oss vault-ent; do
  "$GOLD_ROOT/scripts/vault-wait.sh" "$n" active
done
"$GOLD_ROOT/scripts/vault-status.sh"
