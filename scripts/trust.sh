#!/usr/bin/env bash
# scripts/trust.sh trust|untrust|status: make the Mac (Chrome, Safari, and
# /usr/bin/curl through the keychain) trust the lab CA, so both Vault UIs load
# without warnings. The app itself (127.0.0.1:8240) is plain HTTP.
# Pattern: vault_reference.
#
#   trust     add vault-tls/ca-chain.pem to the System keychain as a trusted root (sudo)
#   untrust   remove it again (sudo)
#   status    is the CA trusted, and does macOS accept both Vault UIs?
set -euo pipefail
ROOT="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
KEYCHAIN=/Library/Keychains/System.keychain
CA="$ROOT/vault-tls/ca-chain.pem"
URLS=(https://localhost:8220/ui/ https://localhost:8230/ui/)

info() { printf '==> %s\n' "$*"; }
warn() { printf '\033[33m!!\033[0m %s\n' "$*" >&2; }
die() { printf '\033[31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

[ -s "$CA" ] || die "$CA missing: make gen-certs"
bc=$(openssl x509 -in "$CA" -noout -ext basicConstraints 2>/dev/null || true)
[[ $bc == *CA:TRUE* ]] || die "$CA is not a CA certificate."

subject() { openssl x509 -in "$CA" -noout -subject | sed 's/^subject= *//'; }
sha1() { openssl x509 -in "$CA" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d :; }
cn() { openssl x509 -in "$CA" -noout -subject -nameopt multiline | sed -n 's/^ *commonName *= *//p'; }
# Output captured, not piped into grep -q: under pipefail an early grep exit fails the pipe.
present() { local all; all=$(security find-certificate -a -Z "$KEYCHAIN" 2>/dev/null || true); grep -qi "SHA-1 hash: $(sha1)" <<<"$all"; }
# Trusted = in the System keychain AND in the admin trust settings (a
# self-signed root always "verifies" against itself, so verify-cert proves nothing).
trusted() { local ts; present || return 1; ts=$(security dump-trust-settings -d 2>/dev/null || true); grep -qF "$(cn)" <<<"$ts"; }

# Apple's curl trusts the keychain, like the browsers: 0 accepted, 60 rejected.
check_uis() {
  local url rc
  for url in "${URLS[@]}"; do
    rc=0
    /usr/bin/curl -s -o /dev/null "$url" 2>/dev/null || rc=$?
    case $rc in
    0) info "$url: certificate accepted by macOS" ;;
    60) warn "$url: certificate NOT accepted (make trust)" ;;
    *) info "$url not reachable (curl exit $rc): make up to check it" ;;
    esac
  done
}

case "${1:-status}" in
trust)
  if trusted; then info "already trusted: $(subject)"
  else
    info "trusting $(subject) in the System keychain (asks for your password)"
    sudo security add-trusted-cert -d -r trustRoot -k "$KEYCHAIN" "$CA"
    info "trusted: $(subject)"
    info "Quit and reopen Chrome (Cmd+Q) so it picks up the new trust."
  fi
  check_uis
  ;;
untrust)
  if present; then sudo security delete-certificate -Z "$(sha1)" "$KEYCHAIN" >/dev/null; info "removed: $(subject)"
  else info "not in the keychain: $(subject)"; fi
  ;;
status)
  if trusted; then info "trusted: $(subject)"
  elif present; then warn "in the keychain but NOT trusted: $(subject): make trust"
  else warn "not trusted: $(subject): make trust"; fi
  check_uis
  ;;
*) die "usage: trust.sh trust|untrust|status" ;;
esac
