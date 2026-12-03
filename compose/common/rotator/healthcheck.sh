#!/bin/sh
# Healthy when every target role has its files on disk AND the last fully
# successful pass is recent. Files alone stay "healthy" while the rotator
# cannot reach or log in to Vault and every secret-id quietly expires.
set -eu
for role in $TARGET_ROLES; do
  for f in role-id secret-id metadata.json; do [ -s "/run/approle/$role/$f" ] || exit 1; done
done
last=$(cat /tmp/last-pass 2>/dev/null || echo 0)
[ $(($(date +%s) - last)) -le $((${CHECK_INTERVAL_SECONDS:-43200} + 120)) ]
