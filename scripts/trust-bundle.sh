#!/usr/bin/env bash
# scripts/trust-bundle.sh — both PKI roots (Terraform outputs of vault-oss and
# vault-ent) into .secrets/vault/trust-bundle.pem. nginx verifies the
# backend's Vault-issued certificate against it, so it holds both roots before
# any cutover. Written in place: the file is bind-mounted into the frontend.
set -euo pipefail
umask 022
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
out="$GOLD_STATE/trust-bundle.pem"
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
for r in vault-oss vault-ent; do
  "$GOLD_ROOT/scripts/tf.sh" "$r" output -raw ca_certificate >>"$tmp"
  echo >>"$tmp"
done
n=$(grep -c 'BEGIN CERTIFICATE' "$tmp")
[ "$n" -eq 2 ] || { echo "trust-bundle: expected 2 certificates, got $n" >&2; exit 1; }
if [ -s "$out" ] && cmp -s "$tmp" "$out"; then
  echo "trust-bundle: unchanged"
else
  cat "$tmp" >"$out"
  chmod 644 "$out"
  echo "trust-bundle: wrote .secrets/vault/trust-bundle.pem (OSS + Enterprise PKI roots)"
fi
