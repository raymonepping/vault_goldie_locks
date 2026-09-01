# Vault AirLock

## Purpose

AirLock is the controlled boundary for moving non-regenerable KV-v2 state between the Vault OSS
root namespace and the Vault Enterprise `app-production/` namespace. Secret engines, policies,
auth methods, PKI roles, and database roles are recreated. Static KV values cannot be recreated;
an authorized process must read and write them.

The security claim is deliberately precise:

> Plaintext exists transiently in the isolated AirLock worker heap. AirLock never intentionally
> persists, logs, displays, caches, exports, or retains it as migration evidence.

AirLock supports both OSS → Enterprise and Enterprise → OSS. Disabling the Goldie Locks Enterprise
application client never stops, seals, deletes, retires, or otherwise harms Vault Enterprise.

## Protected subtree

The demonstration allowlists only:

```text
secret/changing-locks/static/**
```

Application configuration and portable migration control state remain outside this boundary:

```text
secret/changing-locks/config
secret/changing-locks/migration
secret/changing-locks/airlock-proof/<runId>
```

This prevents a caller from converting AirLock into a namespace-wide export mechanism.

## Identity separation

Each Vault has four dedicated namespace-local AirLock AppRoles and one migration-controller
AppRole:

| Identity | Source/Destination capability | Token lifetime |
|---|---|---:|
| `airlock-reader` | Read/list only below the static subtree | 10 minutes |
| `airlock-writer` | Create/update only below the static subtree | 10 minutes |
| `airlock-verifier` | Read/list only on the destination subtree | 10 minutes |
| `airlock-attestor` | Create-only immutable proof paths | 10 minutes |
| `migration-controller` | Read/write migration state; read-only proofs | 1 hour |

The ordinary application policy can read `config`; it has no access to migration control state,
AirLock static values, or AirLock proof artifacts. Each operation is sent over a private internal
API to a hardened AirLock service, which forks a short-lived worker with an isolated heap. The
application backend does not mount any AirLock AppRole credentials.

The worker authenticates scoped identities, calls `auth/token/revoke-self` for every token in a
`finally` block, returns only value-free evidence over IPC, and exits. The private service has no
host port and requires a control token supplied through a read-only file rather than an environment
variable.

## Transfer algorithm

For each selected allowlisted path AirLock:

1. Reads KV metadata through the source-reader identity.
2. Selects the current version or every recoverable version.
3. Reads one source value into process memory.
4. Writes it with KV-v2 CAS through the destination-writer identity.
5. Reads the written destination version through the verifier identity.
6. Compares canonical values using HMAC-SHA-256 with a random, run-local key.
7. Writes a value-free immutable proof through create-only attestor identities in both Vaults.
8. Overwrites mutable HMAC key buffers where practical and drops secret-bearing references.
9. Revokes all AirLock tokens and terminates the worker process.

Node.js and other garbage-collected runtimes cannot guarantee cryptographic zeroization of every
temporary object or runtime copy. AirLock therefore does not claim guaranteed memory zeroization;
its defensible controls are short object lifetimes, practical mutable-buffer overwrite, isolated
heap termination, disabled core dumps, and absence of persistent secret-bearing output.

Only path names, version mappings, Vault audit request IDs, counts, timestamps, and Boolean proof
outcomes are returned. HMAC values and secret values are never returned.

## Version policies

The UI exposes two explicit policies:

- **Current only** — copy the source current version unless it already matches the destination
  current version.
- **All versions** — copy every recoverable source version in ascending order. An existing
  destination history must be an exact prefix of the source history. AirLock appends the missing
  suffix and refuses divergent or longer destination histories.

For an empty target with contiguous source history this recreates recoverable versions with matching
version numbers. When source history contains deleted/destroyed gaps, AirLock preserves recoverable
value order and records the explicit source-to-destination version mapping instead of fabricating
missing values. For an existing prefix it appends only the missing suffix.
AirLock deliberately skips soft-deleted versions and never attempts to undelete or resurrect them.
Destroyed versions are irrecoverable and cannot be migrated. Neither kind of missing value is
fabricated.
Custom metadata is copied when **All versions** is selected. The destination per-key `max_versions`
is raised before transfer when necessary so copying a long history cannot evict its earliest values.

## Cutover gate and evidence

The KV-authority action is blocked until its request identifies an exact successful AirLock proof
`runId`. The migration controller reads that immutable artifact directly from the destination Vault;
it does not trust evidence embedded in application-writable state or submitted request fields.
Immediately before cutover, it checks each source path's current version against the proof inventory.
If a source value changed after the AirLock run, the proof is stale and the operator must run
AirLock again.

Each non-secret proof is written once to both Vaults with KV-v2 `cas: 0` at:

```text
secret/changing-locks/airlock-proof/<runId>
```

The attestor policy has `create` but not `update`, making a successful run artifact immutable:

```json
{
  "runId": "uuid",
  "direction": "to-enterprise",
  "history": "all",
  "paths": 1,
  "versionsWritten": 3,
  "versionsVerified": 3,
  "versionsSkipped": 0,
  "verified": true,
  "completedAt": "ISO-8601 timestamp",
  "inventory": [
    { "path": "changing-locks/static/customer-api", "currentVersion": 3 }
  ]
}
```

Migration schema version 4 stores only the selected reference:

```json
{
  "airlock_run_id": "uuid"
}
```

Even if this reference were altered, cutover can succeed only when the referenced immutable proof
exists, matches the requested direction and `runId`, is verified, and passes a live freshness check.

The detailed API result additionally includes source and destination Vault request IDs so the run
can be correlated with both Vault audit devices without exposing secret data.

## API

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/airlock/inventory?direction=to-enterprise` | List paths and version counts without values |
| `POST` | `/api/airlock/push` | Transfer and verify current or all recoverable versions |
| `POST` | `/api/migration/cutover-kv` | Cut over using an exact immutable `airlockRunId` |

Example request body:

```json
{
  "direction": "to-enterprise",
  "history": "all"
}
```

An optional `paths` array can narrow a run further, but every path must remain beneath the fixed
AirLock prefix.

## Runtime hardening

The AirLock service uses a read-only root filesystem, a bounded `noexec`/`nosuid` tmpfs, all Linux
capabilities dropped, `no-new-privileges`, disabled core dumps, a PID limit, no persistent volumes,
read-only credential mounts, no host port, and explicit init/process reaping. Worker stdout and
stderr are ignored so secret-bearing request bodies cannot become application logs.

## Explicit non-goals

AirLock does not:

- Export or import non-exportable Transit keys.
- Migrate PKI private keys.
- Reproduce destroyed KV data.
- Reproduce deletion tombstones.
- Bulk-export a namespace.
- Claim zero-plaintext computation.
- Claim guaranteed memory zeroization in a garbage-collected runtime.
- Stop or mutate the availability of Vault Enterprise.
