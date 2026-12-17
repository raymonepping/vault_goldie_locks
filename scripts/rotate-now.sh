#!/usr/bin/env bash
# scripts/rotate-now.sh <oss|ent|seal> <role> — ask a rotator to replace one
# secret-id now (it wakes within 5s, issues a new one, destroys the old one).
set -euo pipefail
# shellcheck source=scripts/names.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/names.sh"
c=${1:?cluster}
role=${2:?role}
case "$c" in
oss | ent)
  case "$role" in
  backend-app | migration-controller | airlock-reader | airlock-writer | airlock-verifier | airlock-attestor) ;;
  *) echo "ROLE must be one of the six application roles" >&2; exit 64 ;;
  esac ;;
seal)
  case "$role" in seal-oss | seal-ent) ;; *) echo "For CLUSTER=seal, ROLE must be seal-oss or seal-ent" >&2; exit 64 ;; esac ;;
*) echo "CLUSTER must be oss, ent or seal" >&2; exit 64 ;;
esac
podman exec "$(gold_container "$c-rotator")" touch "/run/approle/$role/rotate-now"
echo "rotation of $c/$role requested; watch: make agents-status"
