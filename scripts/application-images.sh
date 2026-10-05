#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
IMAGE_PREFIX="${GOLDIE_IMAGE_PREFIX:-localhost/vault-goldie-locks}"
IMAGE_TAG="${GOLDIE_IMAGE_TAG:-latest}"
ACTION="${1:-build}"

backend_image="${IMAGE_PREFIX}-backend:${IMAGE_TAG}"
frontend_image="${IMAGE_PREFIX}-frontend:${IMAGE_TAG}"
airlock_image="${IMAGE_PREFIX}-airlock:${IMAGE_TAG}"

usage() {
  cat <<'EOF'
Usage:
  ./scripts/application-images.sh build
  ./scripts/application-images.sh push
  ./scripts/application-images.sh build-and-push

Environment:
  GOLDIE_IMAGE_PREFIX  Image prefix, optionally including a registry namespace.
                       Default: localhost/vault-goldie-locks
  GOLDIE_IMAGE_TAG     Image tag. Default: latest

Examples:
  ./scripts/application-images.sh build

  GOLDIE_IMAGE_PREFIX=docker.io/raymonepping/vault-goldie-locks \
  GOLDIE_IMAGE_TAG=v1.0.0 \
    ./scripts/application-images.sh build-and-push

  GOLDIE_IMAGE_PREFIX=ghcr.io/raymonepping/vault-goldie-locks \
  GOLDIE_IMAGE_TAG=v1.0.0 \
    ./scripts/application-images.sh build-and-push

The push actions require an authenticated `podman login` for the selected registry.
EOF
}

require_podman() {
  command -v podman >/dev/null 2>&1 || {
    echo "ERROR: Required command 'podman' is not installed." >&2
    exit 1
  }
  podman info >/dev/null 2>&1 || {
    echo "ERROR: The Podman machine is not available (podman machine start)." >&2
    exit 1
  }
}

build_images() {
  GOLDIE_IMAGE_PREFIX="${IMAGE_PREFIX}" GOLDIE_IMAGE_TAG="${IMAGE_TAG}" \
    "${SCRIPT_DIR}/app-build.sh" backend airlock frontend
  echo "PASS: Goldie Locks application images built."
  podman image ls --format '{{.Repository}}:{{.Tag}}\t{{.ID}}\t{{.Size}}' \
    --filter "reference=${IMAGE_PREFIX}-*:${IMAGE_TAG}"
}

push_images() {
  if [[ "${IMAGE_PREFIX}" != */* || "${IMAGE_PREFIX}" == localhost/* ]]; then
    echo "ERROR: GOLDIE_IMAGE_PREFIX must include a registry namespace before pushing." >&2
    echo "Example: docker.io/raymonepping/vault-goldie-locks" >&2
    exit 1
  fi

  for image in "${backend_image}" "${airlock_image}" "${frontend_image}"; do
    echo "Pushing ${image}"
    podman push "${image}"
  done

  echo "PASS: Goldie Locks application images pushed."
}

case "${ACTION}" in
  build)
    require_podman
    build_images
    ;;
  push)
    require_podman
    push_images
    ;;
  build-and-push)
    require_podman
    build_images
    push_images
    ;;
  -h|--help|help)
    usage
    ;;
  *)
    echo "ERROR: Unsupported action '${ACTION}'." >&2
    usage >&2
    exit 1
    ;;
esac
