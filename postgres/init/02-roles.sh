#!/bin/sh
# postgres/init/02-roles.sh — the two accounts the Vaults connect as. Runs
# once, on an empty volume. Passwords are read from a mounted file, not the
# environment, and passed to psql as variables (never in a command line).
#
#   vault_oss_mgmt  vault-oss's connection user
#   vault_ent_mgmt  vault-ent's connection user
#
# Each has CREATEROLE (creates and drops its own dynamic roles; PostgreSQL 16+
# gives the creator ADMIN on them) and holds, WITH GRANT OPTION, exactly what
# the backend-app role hands on: CONNECT, schema USAGE, DML on the tables and
# USAGE/SELECT on the sequences. Neither is a superuser, so rotating their
# passwords ("rotate root") takes nothing away from a human DBA.
set -eu

. /run/secrets/postgres/postgres.env
: "${VAULT_OSS_MGMT_PASSWORD:?missing in postgres.env}"
: "${VAULT_ENT_MGMT_PASSWORD:?missing in postgres.env}"

for pair in "$GOLD_DB_MGMT_USER_OSS:$VAULT_OSS_MGMT_PASSWORD" "$GOLD_DB_MGMT_USER_ENT:$VAULT_ENT_MGMT_PASSWORD"; do
  user=${pair%%:*}
  pw=${pair#*:}
  psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
    -v db="$POSTGRES_DB" -v u="$user" -v pw="$pw" <<'SQL'
CREATE ROLE :"u" WITH LOGIN CREATEROLE PASSWORD :'pw';
GRANT CONNECT ON DATABASE :"db" TO :"u" WITH GRANT OPTION;
GRANT USAGE ON SCHEMA public TO :"u" WITH GRANT OPTION;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO :"u" WITH GRANT OPTION;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO :"u" WITH GRANT OPTION;
-- PostgreSQL 16+ makes the creator ADMIN of a role it creates, but without
-- INHERIT; the revocation statement's pg_terminate_backend() then fails for a
-- role that still has a session. 'inherit' lets it end its own roles' sessions.
ALTER ROLE :"u" SET createrole_self_grant = 'inherit';
SQL
  echo "02-roles: created $user"
done
