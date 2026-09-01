# Phase 1: OSS-connected application

## Status

The Changing the Locks application is operational at <http://127.0.0.1:8240>.

```text
Browser
  |
  | HTTP localhost:8240
  v
nginx frontend
  |
  | HTTPS backend.local:3443
  | certificate verified against the Vault OSS root CA
  v
Node.js backend
  |-- AppRole -----------------------> Vault OSS
  |-- Transit encrypt/decrypt -------> customer-data
  |-- PKI issue/reload --------------> pki/issue/backend-app
  `-- dynamic PostgreSQL pool -------> database/creds/backend-app
                                           |
                                           v
                                    PostgreSQL demo_items
```

Only nginx is exposed for application traffic. The backend HTTPS listener and PostgreSQL remain on
the internal Docker network.

## Start and verify

The normal project start command now includes the trust plane and application:

```bash
./scripts/start-vault-oss.sh
```

Run the application integration proof with:

```bash
./scripts/verify-app.sh
```

The verifier proves:

- AppRole-backed application health and safe status reporting.
- CRUD through the browser-facing nginx route.
- Transit ciphertext is stored in PostgreSQL inside a `vault-transit://vault-oss/...` envelope.
- The CRUD plaintext is not present in the stored database value or backend logs.
- A new dynamic PostgreSQL pool is validated and made active before the old pool drains.
- The old database lease is revoked after draining.
- A new PKI certificate replaces the live TLS context without restarting the backend process.
- The backend has recorded zero request errors through the test sequence.

## Dashboard controls

The expanded operator dashboard uses a 1580-pixel desktop canvas and includes:

- A Vault Reference-inspired product header, section navigation, environment context, and fixed
  signature footer with direct links to Vault OSS and the Reference Stack.
- Functional hash-routed workspaces at `#locks`, `#records`, and `#activity`; `#overview` retains
  the complete dashboard.
- Live availability, request, error, database rotation, TLS reload, and Transit counters.
- Optional ten-second auto-refresh with last-sync state.
- Interactive proof actions on all three lock cards.
- Record creation, editing/re-encryption, deletion, search, and encrypted-only filtering.
- Safe sample-record generation for demonstrations.
- A session-local operator timeline that records proof and CRUD actions.
- Responsive layouts for narrower desktop, tablet, and mobile widths.

## The three locks

### Lock 1: PKI / TLS

The backend requests a one-hour `backend.local` certificate from Vault OSS during startup. It
serves HTTPS internally on port `3443`. nginx uses the exported OSS root CA, verifies the
certificate name and chain, and proxies `/api/*` over that verified connection.

The **Reload certificate** action requests new key material and calls the Node.js server's live TLS
context replacement. The process and request counters remain continuous while the certificate
generation increases.

### Lock 2: dynamic database credentials

The backend has no static PostgreSQL password. It requests a leased identity from
`database/creds/backend-app`, builds a new connection pool, and validates that pool before making it
active. During rotation it atomically switches new queries to the new pool, drains the previous
pool, and revokes the previous lease.

The UI exposes only the stable username prefix and an eight-character identity fingerprint. It
never exposes the database username's full generated suffix or password.

Automatic rotation is scheduled five minutes before lease expiry. A transient rotation failure is
retried after 30 seconds while the current pool remains active.

### Lock 3: Transit encryption

CRUD values are encrypted through `transit/encrypt/customer-data` before insertion. PostgreSQL
stores an application envelope such as:

```text
vault-transit://vault-oss/root/customer-data/vault%3Av1%3A...
```

Reads parse the envelope first and route its ciphertext to Vault OSS for decryption. A bare
`vault:v1:` ciphertext is rejected because it does not identify its source cluster. This routing
boundary is the seam that the future Enterprise dual-read phase will extend.

Plaintext is returned only by the intentional CRUD read path to the local browser. It is never
stored in PostgreSQL, emitted by the status endpoint, or written to application logs.

## Safe API surface

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/health` | Minimal liveness response |
| `GET` | `/api/status` | Safe three-lock state and counters |
| `GET` | `/api/items` | Read and decrypt application records |
| `POST` | `/api/items` | Encrypt and create a record |
| `PUT` | `/api/items/:id` | Encrypt and replace a record |
| `DELETE` | `/api/items/:id` | Delete a record |
| `POST` | `/api/actions/rotate-database` | Swap pools, drain, and revoke |
| `POST` | `/api/actions/renew-certificate` | Issue and live-reload TLS material |
| `POST` | `/api/actions/test-transit` | Run an ephemeral encrypt/decrypt proof without persistence |

Vault tokens, RoleIDs, SecretIDs, private keys, database passwords, raw lease IDs, and the KV demo
secret are never returned by these endpoints.

## Local-demo boundary

- The UI and action endpoints have no user authentication because they bind to localhost only.
- Browser-to-nginx traffic is HTTP; nginx-to-backend traffic uses verified Vault-issued TLS.
- The backend reads its AppRole bootstrap material from an ignored, read-only bind mount.
- The application policy can revoke a lease by ID so the backend can retire its own drained
  database identity. The backend retains only the lease IDs it requested.
- This is an observable migration demonstration, not a production web security profile.

## Enterprise migration seam

> This seam is now implemented. See [05_enterprise_cutover.md](./05_enterprise_cutover.md) for the
> live state machine and verification results.

The next phase should add a second Vault client and explicit routing registry rather than replacing
the OSS client in place. The UI already separates PKI, database, and Transit state, and ciphertexts
already identify their source cluster. That permits the later sequence:

1. Add the Enterprise trust plane alongside OSS.
2. Add overlapping PKI trust.
3. Switch dynamic database issuance and drain the OSS pool.
4. Route new Transit writes to Enterprise while retaining OSS reads.
5. Migrate legacy envelopes and show the OSS ciphertext counter reach zero.
