-- postgres/init/01-schema.sql — runs once, on an empty volume, connected to
-- the database named by POSTGRES_DB (changing_locks). Owned by the superuser;
-- nobody else owns anything here.

-- Nobody connects unless granted: Vault grants CONNECT to each dynamic role.
DO $$ BEGIN EXECUTE format('REVOKE CONNECT ON DATABASE %I FROM PUBLIC', current_database()); END $$;

CREATE TABLE IF NOT EXISTS demo_items (
  id BIGSERIAL PRIMARY KEY,
  name TEXT NOT NULL,
  encrypted_value TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO demo_items (name, encrypted_value)
VALUES ('oss-baseline', NULL);
