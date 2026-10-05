#!/usr/bin/env bash
# scripts/backup.sh — everything needed to bring this lab back:
#
#   vault-s.snap        Raft snapshot of vault-s (holds both Transit seal keys)
#   vault-oss.snap      Raft snapshot of vault-oss
#   vault-ent.snap      Raft snapshot of vault-ent (namespace app-production)
#   changing_locks.sql  pg_dump of the application database
#   globals.sql         pg_dumpall --globals-only (vault_oss_mgmt, vault_ent_mgmt, …)
#   secrets.tar         .secrets/{vault,terraform,tls,postgres,app}
#
# A snapshot is useless without the matching init files (unseal key, root
# tokens), and the oss/ent snapshots are useless without vault-s's Transit
# keys: keep all of it together. Written to backups/<UTC timestamp>/, mode 0600.
set -euo pipefail
umask 077
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
cd "$GOLD_ROOT"

dest="backups/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$dest"
chmod 700 backups "$dest"

for node in $GOLD_NODES; do
  vault_node "$node"
  vault_root "$(vault_cluster_of "$node")"
  vault operator raft snapshot save "$dest/$node.snap"
  echo "backup: $node snapshot saved"
done
unset VAULT_TOKEN

db=$(gold_conf GOLD_DB_NAME)
podman exec gold-postgres pg_dump -U postgres -d "$db" >"$dest/$db.sql"
podman exec gold-postgres pg_dumpall -U postgres --globals-only >"$dest/globals.sql"
echo "backup: $db dumped"

parts=""
for p in vault terraform tls postgres app; do [ -e ".secrets/$p" ] && parts="$parts $p"; done
# shellcheck disable=SC2086
tar -cf "$dest/secrets.tar" -C .secrets $parts
chmod 600 "$dest"/*
echo "backup: written to $dest/ ($(du -sh "$dest" | cut -f1))"
