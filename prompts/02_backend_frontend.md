# Backend and frontend change prompt

```text
Extend the connected application without weakening its migration contract.

Backend requirements:
1. Keep Vault credentials and migration-controller operations server-side.
2. Preserve envelope-routed Transit dual reads and active-authority writes.
3. Rotate database pools with validate, atomic swap, drain, and old-lease revocation.
4. Reload PKI material in process after validating the replacement certificate.
5. Store only ciphertext in PostgreSQL; plaintext may appear only in intentional CRUD responses and
   transient cryptographic boundaries.
6. Return safe status and proof metadata, never credentials, values, HMACs, raw leases, or keys.
7. Enforce schema-v4 migration gates and verify exact immutable AirLock run IDs at the destination.

Frontend requirements:
1. Keep Overview concise; put lock controls, records, activity, and migration in their named routes.
2. Render the authority and namespace from live /api/status data, including loading/error states.
3. Make every migration prerequisite visible and disable actions until its gate passes.
4. Let the operator select current/all KV history and explicitly select the returned AirLock runId.
5. Describe client deactivation accurately; never offer to retire Vault Enterprise.
6. Never place bootstrap material or static secret values in browser state.

Update API tests and docs/10_api_reference.md. Run npm test --prefix app/backend and
./scripts/verify-app.sh when the local stacks are available.
```
