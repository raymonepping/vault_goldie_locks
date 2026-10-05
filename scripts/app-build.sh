#!/usr/bin/env bash
# scripts/app-build.sh [backend|airlock|frontend …] — build the app images with
# podman build. Tags: ${GOLDIE_IMAGE_PREFIX}-<target>:${GOLDIE_IMAGE_TAG}
# (config/defaults.env: localhost/vault-goldie-locks, latest; the shell
# environment wins, which is how scripts/application-images.sh publishes).
#
# macOS provenance xattrs make the build context carry AppleDouble ._ files,
# which break JS builds ("Unexpected \x00"). Strip them, keep ._* in each
# .containerignore, and keep COPYFILE_DISABLE set.
set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
export COPYFILE_DISABLE=1
prefix=${GOLDIE_IMAGE_PREFIX:-$(gold_conf GOLDIE_IMAGE_PREFIX)}
tag=${GOLDIE_IMAGE_TAG:-$(gold_conf GOLDIE_IMAGE_TAG)}

targets=${*:-backend airlock frontend}
for t in $targets; do
  case "$t" in
  backend | airlock) ctx="$GOLD_ROOT/app/backend" target=(--target "$t") ;;
  frontend) ctx="$GOLD_ROOT/app/frontend" target=() ;;
  *) echo "app-build: unknown target '$t' (backend|airlock|frontend)" >&2; exit 64 ;;
  esac
  xattr -rc "$ctx" 2>/dev/null || true
  find "$ctx" -name '._*' -not -path '*/node_modules/*' -delete 2>/dev/null || true
  echo "app-build: building $prefix-$t:$tag"
  # --format docker: the OCI format drops HEALTHCHECK.
  podman build -q --format docker "${target[@]}" \
    --build-arg NODE_IMAGE="$(gold_conf NODE_IMAGE)" \
    --build-arg NGINX_IMAGE="$(gold_conf NGINX_IMAGE)" \
    -t "$prefix-$t:$tag" -f "$ctx/Containerfile" "$ctx" >/dev/null
done
