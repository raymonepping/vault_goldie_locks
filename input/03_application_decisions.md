# Connected-application decisions

- Frontend URL: `http://127.0.0.1:8240`; nginx is the only published application service.
- The backend is a private Node.js HTTPS service on port 3443; nginx validates its active Vault
  certificate against the overlapping trust bundle.
- Dynamic database rotations use validate, atomic swap, drain, and old-lease revocation.
- Transit envelopes identify the authority, namespace, key, and ciphertext so reads can be routed
  during migration.
- Plaintext is intentional only in local CRUD responses and transient crypto/KV movement. It must
  not appear in PostgreSQL, status, proofs, or logs.
- Runtime application identities cannot access migration state, static AirLock KV, or proofs.
- The backend holds separate controller credentials and is therefore inside the migration-control
  trust boundary; this residual boundary must be stated honestly.
- AirLock is a hardened private service with separately mounted least-privilege identities. Its
  credentials never enter the browser or backend container.
- Local control endpoints are unauthenticated because all published ports bind to loopback. Add
  authentication and CSRF protection before any shared or non-local deployment.
- Forward and reverse paths preserve dual Transit reads until the legacy envelope count is zero.
- Deactivating a client never stops, seals, deletes, or reconfigures Vault Enterprise itself.
