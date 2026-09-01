# Vault OSS baseline decisions

- Host API/UI: `http://127.0.0.1:8220`; container API: `http://vault-oss:8200`.
- Port 8200 is intentionally not published because Vault Reference already uses it.
- Vault cluster traffic, PostgreSQL, backend, and AirLock remain internal.
- PostgreSQL service: `postgres:5432`, database `changing_locks`.
- OSS storage: persistent file storage for repeatable local demonstrations.
- KV paths: configuration at `secret/changing-locks/config`, static migration data below
  `secret/changing-locks/static/`, schema-v4 state at `secret/changing-locks/migration`, and
  immutable proofs below `secret/changing-locks/airlock-proof/`.
- Transit key: `customer-data`, non-exportable.
- PKI and database roles: `backend-app`.
- Runtime application, migration controller, AirLock reader, writer, verifier, and proof-attestor
  are distinct AppRole principals.
- Generated bootstrap material stays in `.secrets/` and never reaches the browser or repository.
- OSS is retained as the reverse-migration target even after forward cutover.
