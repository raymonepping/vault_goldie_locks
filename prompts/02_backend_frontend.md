# Follow-up implementation prompt: OSS-connected demo application

> Implemented. The resulting application and verification contract are documented in
> `docs/03_phase1_application.md`. Retain this prompt as the original acceptance criteria.

Build the small backend/frontend application for Phase 1 of Changing the Locks against the
operational contract in `docs/02_phase1_oss_baseline.md`.

Requirements:

1. Use AppRole to authenticate the backend to Vault OSS; never send Vault tokens, RoleIDs, or
   SecretIDs to the browser.
2. Obtain dynamic credentials from `database/creds/backend-app`. Implement a credential provider
   that validates a new connection pool, atomically makes it active, and gracefully drains the old
   pool.
3. Use `transit/encrypt/customer-data` and `transit/decrypt/customer-data` for demo record values.
   Persist an application envelope that identifies `vault-oss`, the key name, key version metadata,
   and the Vault ciphertext; do not rely on `vault:v1:` to identify the cluster.
4. Obtain a certificate through `pki/issue/backend-app` and support reload without terminating the
   backend process.
5. Provide CRUD endpoints backed by the existing `demo_items` table.
6. Provide health and proof endpoints that reveal only safe operational facts: active Vault label,
   database identity prefix, lease TTL, certificate issuer/expiry, ciphertext counts, and request
   error metrics.
7. Build a compact frontend that visualizes the three locks—PKI, database identity, and Transit—so
   the same UI can later show OSS and Enterprise side by side.
8. Include continuous tests for AppRole login, credential rotation/pool draining, Transit envelope
   routing, certificate reload, and absence of plaintext or credentials in logs/API responses.
9. Keep the frontend and backend ports localhost-only and choose unused ports after checking the
   live host/container port inventory.

Do not add Vault Enterprise yet. First prove the full application baseline against OSS and record
repeatable zero-error behavior that the migration phases can compare against.
