#!/usr/bin/env bash
# scripts/app-up.sh — start the app stack: rotators first (compose orders the
# rest on their health), then AirLock, the backend and the frontend.
set -euo pipefail
umask 077
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"

[ -s "$GOLD_STATE/trust-bundle.pem" ] || { echo "app-up: no trust bundle yet — run make tf-all" >&2; exit 1; }
"$GOLD_ROOT/scripts/rotator-bootstrap.sh" oss ent

# Shared secret between the backend and AirLock (AirLock's control API). Not
# a Vault credential; generated once.
mkdir -p "$GOLD_ROOT/.secrets/app"
chmod 700 "$GOLD_ROOT/.secrets/app"
[ -s "$GOLD_ROOT/.secrets/app/airlock-control-token" ] || {
  openssl rand -hex 32 >"$GOLD_ROOT/.secrets/app/airlock-control-token"
  echo "app-up: generated the AirLock control token"
}

prefix=${GOLDIE_IMAGE_PREFIX:-$(gold_conf GOLDIE_IMAGE_PREFIX)}
tag=${GOLDIE_IMAGE_TAG:-$(gold_conf GOLDIE_IMAGE_TAG)}
missing=""
for t in backend airlock frontend; do podman image exists "$prefix-$t:$tag" || missing="$missing $t"; done
[ -z "$missing" ] || "$GOLD_ROOT/scripts/app-build.sh" $missing

"$GOLD_ROOT/scripts/network.sh"
"$GOLD_ROOT/scripts/compose.sh" app up -d
"$GOLD_ROOT/scripts/compose.sh" app rm -f volume-init # finished one-shot
echo
echo "Goldie Locks: http://127.0.0.1:$(gold_conf GOLD_PORT_WEB)/"
