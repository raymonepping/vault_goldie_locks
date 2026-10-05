#!/usr/bin/env bash
# scripts/license.sh [--status] — the Vault Enterprise licence for vault-ent.
#
# The licence is a file, .secrets/vault/license.hclic (0600), mounted read-only
# into vault-ent and named there by license_path. It is not an environment
# variable: those show up in `podman inspect`.
#
# Sources, in order:
#   LICENSE_FILE=<path>                  any .hclic file
#   VAULT_LICENSE in ../vault_reference/.env   imported once; after that this
#                                        project never reads vault_reference
# Never prints the licence. FORCE=1 replaces a licence that is present.
set -euo pipefail
umask 077
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
dest="$GOLD_STATE/license.hclic"

if [ "${1:-}" = --status ]; then
  if [ -s "$dest" ]; then
    echo "licence: present (${dest#"$GOLD_ROOT"/}, $(wc -c <"$dest" | tr -d ' ') bytes)"
  else
    echo "licence: missing — make license LICENSE_FILE=<path to .hclic>"
    exit 1
  fi
  exit 0
fi

mkdir -p "$GOLD_STATE"
chmod 700 "$GOLD_ROOT/.secrets" "$GOLD_STATE"
if [ -s "$dest" ] && [ "${FORCE:-0}" != 1 ]; then
  echo "license: .secrets/vault/license.hclic is present — kept (FORCE=1 to replace)"
  exit 0
fi

tmp=$(mktemp "$GOLD_STATE/license.XXXXXX")
trap 'rm -f "$tmp"' EXIT
if [ -n "${LICENSE_FILE:-}" ]; then
  [ -s "$LICENSE_FILE" ] || { echo "license: $LICENSE_FILE is missing or empty" >&2; exit 1; }
  tr -d '\r\n' <"$LICENSE_FILE" >"$tmp"
  src="$LICENSE_FILE"
else
  ref="$GOLD_ROOT/../vault_reference/.env"
  [ -f "$ref" ] || {
    echo "license: no LICENSE_FILE given and ../vault_reference/.env not found." >&2
    echo "         make license LICENSE_FILE=<path to a Vault Enterprise .hclic>" >&2
    exit 1
  }
  grep -E '^VAULT_LICENSE=' "$ref" | tail -1 | cut -d= -f2- | tr -d '"\r\n' >"$tmp"
  src="VAULT_LICENSE in ../vault_reference/.env (read once)"
fi
[ -s "$tmp" ] || { echo "license: the source holds no licence" >&2; exit 1; }
# Write in place: the file is bind-mounted into vault-ent.
cat "$tmp" >"$dest"
chmod 600 "$dest"
echo "license: written to .secrets/vault/license.hclic from $src ($(wc -c <"$dest" | tr -d ' ') bytes)"
echo "         vault-ent reads it at start; after a replacement: make vault-recreate NODE=ent"
