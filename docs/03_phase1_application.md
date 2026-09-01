# Phase 1: Connected application

The local application at <http://127.0.0.1:8240> is both a usable CRUD application and the proof
surface for changing trust authorities without restarting the workload.

## Components

- nginx serves the browser UI and proxies `/api` to the private HTTPS backend.
- The Node.js backend maintains OSS and Enterprise clients, a dynamically credentialed PostgreSQL
  pool, a reloadable TLS context, and envelope-routed Transit reads.
- PostgreSQL stores item metadata and ciphertext, never the record plaintext.
- AirLock is a separate private service used only for static KV transfer.

The browser receives no Vault token, RoleID, SecretID, database password, or static secret value.

## Application behavior

- CRUD values are encrypted through the active Transit authority before persistence.
- Each ciphertext envelope identifies the Vault authority and namespace needed for decryption.
- Database rotation validates a replacement pool, swaps atomically, drains the old pool, then
  revokes the old lease.
- PKI reload replaces the in-memory TLS context without terminating the process.
- Migration actions preserve dual reads until all stored ciphertext has moved.

The backend has separate runtime application and migration-controller identities. This is stronger
than using one broad token, but the backend process itself remains part of the controller trust
boundary. AirLock credentials are not mounted into the backend.

## Frontend workspaces

| Route | Purpose |
|---|---|
| `/#overview` | Current phase, authority, availability, and migration summary |
| `/#locks` | PKI, database, and Transit controls and proofs |
| `/#records` | Protected-record CRUD and ciphertext routing facts |
| `/#activity` | Operator timeline and counters |
| `/#migration` | Forward/reverse controls and an AirLock transfer chamber with value-free inventory, identity pipeline, immutable proof selection, and version mapping |

## Verification

```bash
./scripts/verify-app.sh
```

The verifier covers CRUD, encrypted persistence, Transit routing, atomic database rotation with old
lease revocation, and in-process TLS reload. See [10_api_reference.md](./10_api_reference.md) for
the HTTP contract and [08_security_model.md](./08_security_model.md) for its deployment boundary.
