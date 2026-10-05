# Changing the Locks — implemented specification

## Purpose

Changing the Locks is a local trust-migration laboratory. A continuously running application moves
between an independent HashiCorp Vault OSS trust plane and the `app-production/` namespace in a
Vault Enterprise reference stack. The application changes its PKI issuer, dynamic database
identity, Transit encryption authority, application configuration, and static KV state without
copying non-exportable keys or persisting migration plaintext.

The project also performs the complete reverse transition. Vault Enterprise is never retired,
stopped, sealed, deleted, or degraded; only this application's namespace-scoped client can be
deactivated after returning to OSS.

> The application stays in the house. Vault changes the locks, replaces the keys, and invalidates
> the old ones. AirLock moves the valuables that cannot be regenerated.

## Implemented scope

| Capability | OSS | Enterprise | Migration method |
|---|---|---|---|
| Application identity | AppRole | Namespace-scoped AppRole | Re-authenticate independently |
| PKI | OSS root and issuance role | Enterprise root and issuance role | Overlapping CA bundle and in-process TLS reload |
| Database credentials | Dynamic `v-oss-*` roles | Dynamic `v-ent-*` roles | Validate new pool, atomic swap, drain and revoke old lease |
| Transit | Non-exportable `customer-data` key | Independent non-exportable key | New-write switch, dual-read envelopes, in-memory re-encryption |
| Application config | KV v2 | Namespace KV v2 | Switch configured authority after gates pass |
| Static KV state | Versioned KV v2 values | Versioned namespace KV v2 values | AirLock current/all-version transfer and immutable proof |
| Migration state | Controller-owned KV v2 | Mirrored controller-owned KV v2 | Schema v4 newest-copy bootstrap |

Both clusters belong to this repository and run on Podman (`make bootstrap`): vault-oss (Vault
Community) and vault-ent (Vault Enterprise, one Raft node each), auto-unsealed through a third node,
vault-s, each with its own Transit key and seal token. Vault Agents are used only on that seal plane
(they keep each node's seal token fresh); the application authenticates itself with AppRole, and
rotators keep every secret-id valid. The project does not claim implementation of k6, Grafana,
Control Groups, Sentinel, quotas, HSM-backed keys, or replication.

## Trust planes and endpoints

```text
Browser
  |
  | http://127.0.0.1:8240
  v
nginx frontend
  |
  | verified HTTPS to backend.local:3443
  v
Goldie Locks backend -------------------------- PostgreSQL
  |                                                  |
  | AppRole / PKI / Database / Transit / KV          | Transit envelopes only
  +---------------- Vault OSS  (vault-oss, https) ----+
  |
  +---------------- Vault Enterprise  (vault-ent, https)
                         namespace: app-production/

vault-oss, vault-ent --- Transit auto-unseal ---> vault-s (keys autounseal-oss, autounseal-ent)

Goldie Locks backend -- private control channel --> AirLock service
                                                      |
                                                      +-- ephemeral worker
                                                      +-- scoped Vault identities
                                                      +-- immutable proof/<runId>
```

Host-published project ports:

| Port | Bind | Service |
|---:|---|---|
| 8220 | `127.0.0.1` | Vault OSS API and UI (TLS, lab CA) |
| 8230 | `127.0.0.1` | Vault Enterprise API and UI (TLS, lab CA) |
| 8229 | `127.0.0.1` | vault-s, the Transit auto-unseal provider (TLS, lab CA) |
| 8240 | `127.0.0.1` | Goldie Locks frontend and proxied API |

PostgreSQL, the HTTPS backend, and AirLock have no host ports. Inside the `gold-internal` Podman
network the backend reaches `https://vault-oss:8200` and `https://vault-ent:8200` directly and
verifies both against the lab CA (`vault-tls/ca-chain.pem`). Ports are defaults in
`config/defaults.env`, overridable in `.env`.

## The three locks

### PKI/TLS

Both CA roots are installed in the nginx trust bundle before cutover. A new leaf certificate is
issued by the target Vault, validated, and installed with Node's in-process TLS context reload. The
backend is not restarted for certificate rotation.

### Dynamic database identity

The target Vault issues a fresh PostgreSQL identity. The backend opens and validates a new pool,
atomically makes it active, drains the previous pool, and revokes the previous Vault lease. Query
retry can self-heal an expired or externally revoked active identity once.

### Transit encryption

The two `customer-data` keys are intentionally independent and non-exportable. PostgreSQL stores an
unambiguous envelope:

```text
vault-transit://<cluster>/<namespace>/<key>/vault:vN:<ciphertext>
```

New writes switch immediately. Reads route by envelope. Existing records are decrypted through the
source Vault and immediately encrypted through the target Vault in process memory; plaintext is not
written to PostgreSQL, disk, logs, or migration evidence.

## AirLock static KV migration

Static KV values are state rather than engine configuration. AirLock handles only the fixed subtree:

```text
secret/changing-locks/static/**
```

The operator selects `current` or `all` recoverable versions. AirLock uses separate reader, writer,
verifier, and create-only attestor identities, one path/version at a time. A hardened private
service forks a short-lived worker and returns only value-free evidence.

Every successful run creates an immutable artifact in both Vaults:

```text
secret/changing-locks/airlock-proof/<runId>
```

The migration controller must read the exact artifact named in the KV cutover request, confirm its
direction and verification result, and re-check source version freshness. Migration schema v4 stores
only `airlock_run_id`; it does not store a forgeable proof body.

## Identity and control-plane separation

| Principal | Allowed responsibility |
|---|---|
| Application AppRole | Config read, Transit encrypt/decrypt, PKI issue, DB credentials and lease revoke |
| Migration controller | Migration state read/write and immutable proof read |
| AirLock reader | Selected static KV read/list |
| AirLock writer | Selected static KV create/update |
| AirLock verifier | Destination static KV read/list |
| AirLock attestor | Proof path create only |

Application AppRoles have no access to migration state, static AirLock payloads, or proof paths.
AirLock credentials are mounted only in the private AirLock container. The backend remains the
migration-controller process, so full backend process compromise remains inside the controller
trust boundary; ordinary application-token compromise does not.

## Migration state schema v4

The controller mirrors state to:

```text
OSS:        secret/changing-locks/migration
Enterprise: app-production/secret/changing-locks/migration
```

Fields:

```json
{
  "version": 4,
  "pki": "oss | enterprise",
  "database": "oss | enterprise",
  "transit_writes": "oss | enterprise",
  "kv": "oss | enterprise",
  "oss_retired": false,
  "enterprise_client_disabled": false,
  "direction": "to-enterprise | to-oss",
  "airlock_run_id": "uuid | null",
  "updated_at": "ISO-8601"
}
```

At startup the controller reads both copies, selects the newest timestamp, configures all runtime
authorities, and only then disables an inactive application client.

## Forward transition

1. Validate and, if necessary, reactivate the Enterprise application client.
2. Issue and hot-reload the Enterprise certificate.
3. Validate and swap to an Enterprise-issued database pool; revoke OSS lease.
4. Switch new Transit writes to Enterprise.
5. Re-encrypt all OSS Transit envelopes through Enterprise.
6. Run AirLock OSS → Enterprise using current or all-version policy.
7. Cut over KV using the exact fresh immutable AirLock `runId`.
8. Close the application's OSS runtime route.

## Reverse transition

1. Reactivate the retained OSS application client.
2. Issue and hot-reload the OSS certificate.
3. Validate and swap to an OSS-issued database pool; revoke Enterprise lease.
4. Switch new Transit writes to OSS.
5. Re-encrypt all Enterprise Transit envelopes through OSS.
6. Run AirLock Enterprise → OSS.
7. Cut over KV using the exact reverse proof `runId`.
8. Deactivate only the Goldie Locks Enterprise application client.

Vault Enterprise and `app-production/` remain initialized, unsealed, healthy, and available.

## Security invariants

- No Vault token, RoleID, SecretID, database password, lease ID, private key, or static KV value is
  returned to the browser or intentionally logged.
- Static KV plaintext exists transiently only in the ephemeral AirLock worker heap.
- Transit migration plaintext exists transiently only in the trusted backend migration path.
- Node.js does not guarantee memory zeroization; the project claims short lifetimes, practical
  mutable-buffer overwrite, dropped references, process termination, disabled core dumps, and no
  persistent secret-bearing output.
- Proof evidence contains paths, version mappings, counts, timestamps, Boolean outcomes, and Vault
  audit request IDs—not values or HMACs.
- Enterprise infrastructure is never retired or harmed by application portability workflows.

## Acceptance criteria

The implementation is complete when:

1. `./scripts/verify-vault-oss.sh` passes.
2. `./scripts/verify-airlock-policies.sh` proves principal separation on both Vaults.
3. `./scripts/verify-airlock.sh` proves matching value-free inventories and immutable schema-v4
   evidence.
4. `./scripts/verify-app.sh` proves CRUD, encrypted persistence, Transit routing, pool rotation and
   revocation, and in-process TLS reload.
5. A nonexistent proof `runId` is rejected and the exact fresh proof is accepted at KV cutover.
6. The forward and reverse workflows complete without stopping Vault Enterprise.

## Documentation map

See [docs/README.md](./README.md) for canonical reading order, runbooks, API details, and historical
input provenance.
