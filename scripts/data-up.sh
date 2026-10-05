#!/usr/bin/env bash
# scripts/data-up.sh — generate the initial PostgreSQL passwords once, then
# start the data stack and wait until it accepts connections.
set -euo pipefail
umask 077
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"

dir="$GOLD_ROOT/.secrets/postgres"
mkdir -p "$dir"
chmod 700 "$dir"
[ -s "$dir/superuser-password" ] || { openssl rand -hex 24 >"$dir/superuser-password"; echo "data-up: generated the superuser password"; }
if [ ! -s "$dir/postgres.env" ]; then
  {
    echo "# Initial passwords; read once by postgres/init/02-roles.sh on an empty volume."
    echo "# After make db-rotate-root only Vault knows them."
    echo "VAULT_OSS_MGMT_PASSWORD=$(openssl rand -hex 24)"
    echo "VAULT_ENT_MGMT_PASSWORD=$(openssl rand -hex 24)"
  } >"$dir/postgres.env"
  echo "data-up: generated .secrets/postgres/postgres.env"
fi

"$GOLD_ROOT/scripts/network.sh"
"$GOLD_ROOT/scripts/compose.sh" data up -d
for _ in $(seq 1 40); do
  if podman exec gold-postgres pg_isready -q -U postgres -d "$(gold_conf GOLD_DB_NAME)" 2>/dev/null; then
    echo "data-up: postgres is ready"
    exit 0
  fi
  sleep 2
done
echo "data-up: postgres did not become ready; see make data-logs" >&2
exit 1
