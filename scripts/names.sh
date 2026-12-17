#!/usr/bin/env bash
# scripts/names.sh: the one place a container name is derived. Sourced; no side effects.
# Compose names a container gold-<service>, the service's own dashes as underscores
# (vault-s -> gold-vault_s), so Podman tools show the whole name. Hostnames keep their dashes.
gold_container() { local s=$1; printf 'gold-%s' "${s//-/_}"; }
