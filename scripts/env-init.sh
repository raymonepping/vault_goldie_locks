#!/usr/bin/env bash
# scripts/env-init.sh — create .env from .env.example. Never overwrites it.
set -euo pipefail
umask 077
ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
if [ -s "$ROOT/.env" ]; then
  echo "env-init: .env exists — nothing to do"
else
  cp "$ROOT/.env.example" "$ROOT/.env"
  echo "env-init: created .env from .env.example"
fi
chmod 600 "$ROOT/.env"
mkdir -p "$ROOT/.secrets"
chmod 700 "$ROOT/.secrets"
