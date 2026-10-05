#!/usr/bin/env bash
# scripts/bootstrap.sh — first run, from zero to verified. Idempotent: every
# step keeps what already exists.
#
#   check → network → certs → Vault nodes (init, seal, fallback tokens)
#   → PostgreSQL + Terraform (seal, oss, ent) + trust bundle + KV seed
#   → root rotation of both database connections
#   → seal plane identity, nodes moved onto the seal agents' tokens
#   → app (rotators, AirLock, backend, frontend) → verify
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
cd "$GOLD_ROOT"
step() { printf '\n\033[1m── %s\033[0m\n' "$*"; }

step "Podman"
./scripts/podman-check.sh
./scripts/network.sh
[ -s .env ] || ./scripts/env-init.sh
./scripts/license.sh --status >/dev/null || { echo "bootstrap: no Vault Enterprise licence — make license [LICENSE_FILE=path]" >&2; exit 1; }
step "TLS"
./scripts/gen-certs.sh
step "Vault nodes"
./scripts/vault-bootstrap.sh
step "PostgreSQL and Terraform"
make --no-print-directory tf-all
# A fresh connection carries the password Terraform was given; only Vault
# should know it. Once rotated, re-running bootstrap does not rotate again.
marker="$GOLD_ROOT/.secrets/postgres/root-rotated"
if [ ! -e "$marker" ]; then
  ./scripts/db-rotate-root.sh
  date -u +%Y-%m-%dT%H:%M:%SZ >"$marker"
fi
step "Seal plane identity"
./scripts/rotator-bootstrap.sh seal
./scripts/seal-up.sh
for c in oss ent; do
  st=$(./scripts/seal-token-status.sh "$c" 2>/dev/null || true)
  grep -q "source: seal agent sink" <<<"$st" || ./scripts/vault-recreate.sh "$c"
done
step "App"
./scripts/app-up.sh
step "Verify"
./scripts/verify.sh
