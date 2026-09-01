# Phase 1: Vault OSS baseline

## Purpose

Vault OSS is the repeatable source and return target for the migration laboratory. Its host API/UI
is <http://127.0.0.1:8220>; port 8200 remains free for the separate Vault Reference stack.

## Topology

```text
host :8220 -> Vault OSS :8200
host :8240 -> nginx :8080 -> backend HTTPS :3443
                              |-> Vault OSS
                              `-> PostgreSQL :5432
private network -> AirLock :8090 (no host port)
```

Vault exposes only its API/UI on localhost. PostgreSQL, the backend, Vault cluster traffic, and
AirLock are container-internal.

## Provisioned primitives

- KV v2 at `secret/`, including application configuration and the allowlisted static subtree.
- Transit key `customer-data`, non-exportable.
- PKI issuer and `backend-app` role for `backend.local`.
- PostgreSQL dynamic role `backend-app` with short-lived credentials.
- Application AppRole with runtime-only access.
- Migration-controller AppRole for portable control state and immutable proof reads.
- Separate AirLock reader, writer, verifier, and create-only proof-attestor AppRoles.

Application identities cannot read migration state, AirLock source values, or proof documents.

## Start and verify

```bash
./scripts/start-vault-oss.sh
./scripts/verify-vault-oss.sh
./scripts/verify-airlock-policies.sh
./scripts/verify-app.sh
```

The start script initializes and unseals OSS when needed, idempotently provisions its engines and
identities, verifies the trust primitives, and starts the application. Generated bootstrap material
lives under `.secrets/`, is ignored by Git, and must never be printed or copied into documentation.

## Stable paths

| Purpose | Path |
|---|---|
| Application configuration | `secret/changing-locks/config` |
| Static KV migration scope | `secret/changing-locks/static/**` |
| Portable state | `secret/changing-locks/migration` |
| Immutable AirLock proof | `secret/changing-locks/airlock-proof/<runId>` |
| Transit | `transit/keys/customer-data` |
| PKI | `pki/roles/backend-app` |
| Database | `database/roles/backend-app` |

The live authority is intentionally not asserted in this document. Read `GET /api/status` or the
frontend because the project supports migration in both directions.
