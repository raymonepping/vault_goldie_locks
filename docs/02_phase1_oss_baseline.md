# Phase 1: Operational Vault OSS Baseline

## Status

The Vault OSS trust plane for the Changing the Locks demo is operational and repeatably
provisioned. It is the source environment that the later Enterprise migration must replace.

```text
Browser / host CLI
        |
        | http://127.0.0.1:8220
        v
  Vault OSS :8200  -------- dynamic credentials --------> PostgreSQL :5432
        |
        +-- KV v2: application configuration
        +-- Transit: non-exportable customer-data key
        +-- PKI: OSS root issuer and backend-app role
        +-- Database: backend-app dynamic role
        +-- AppRole: backend application identity
```

Vault and the application frontend are the only host-published services, and both bind only to
localhost. PostgreSQL, the backend, and Vault's cluster port remain internal to `vault-oss-net`.

## Start, unseal, provision, and verify

From the project root:

```bash
./scripts/start-vault-oss.sh
```

This is the normal entry point after a machine or Docker restart. It:

1. Generates the local PostgreSQL administrator password if it does not exist.
2. Starts PostgreSQL and Vault OSS.
3. Initializes Vault once, or reuses the existing initialization data.
4. Unseals Vault when necessary.
5. Idempotently provisions the baseline engines, policy, and AppRole.
6. Exercises KV, Transit, PKI, AppRole, and dynamic database credentials.
7. Revokes the temporary database credential used by its verification probe.
8. Builds and starts the connected backend and frontend application.

Run a non-mutating health/configuration check with:

```bash
./scripts/verify-vault-oss.sh
```

Vault UI: <http://127.0.0.1:8220/ui>

The root token is intentionally not printed. For local UI administration, retrieve it directly
from `.secrets/vault-oss-init.json`. Do not copy it into source files, shell history, screenshots,
or application configuration.

## Provisioned baseline

| Capability | Path/name | Purpose |
|---|---|---|
| KV v2 | `secret/changing-locks/config` | Baseline application configuration and demo secret |
| Transit | `transit/keys/customer-data` | Non-exportable AES-256-GCM key for application data |
| PKI | `pki/` | Internal OSS root issuer and `backend-app` issuance role |
| Database | `database/config/postgresql` | Vault connection to the internal demo database |
| Dynamic DB role | `database/roles/backend-app` | One-hour PostgreSQL identities, maximum four hours |
| Authentication | `auth/approle/role/backend-app` | Machine identity for the connected backend |
| Policy | `changing-locks-app` | Least-privilege access to the application paths |
| Audit | `file/` | Vault audit records in the `vault-oss-audit` volume |

The generated AppRole bootstrap values are stored in `.secrets/vault-oss-approle.json`. Its
SecretID has a 24-hour lifetime; rerunning the start script creates a current SecretID for the
connected backend.

## Demonstrated invariants

The bootstrap fails unless all of these checks pass:

- Vault is reachable, initialized, and unsealed.
- The application KV value is readable.
- Transit encrypts and decrypts a probe with `customer-data`.
- PKI issues a certificate for `backend.local`.
- AppRole authenticates and its token can read the allowed KV path.
- Vault generates a PostgreSQL identity that can query `demo_items`.
- The probe lease is revoked after use, and the revoked PostgreSQL login is rejected.

## Local-demo security boundary

This baseline is deliberately optimized for a local migration demonstration:

- Vault uses file storage and is a single node.
- Shamir uses one share with a threshold of one.
- TLS is disabled inside the local Docker boundary.
- The only published endpoint is bound to `127.0.0.1:8220`.
- Bootstrap keys, tokens, AppRole material, and the database password live under ignored
  `.secrets/` files with restrictive permissions.

These are not production deployment choices. They keep Phase 1 understandable while preserving
the trust behaviors needed by the later migration.

## Implemented application contract

The backend now authenticates with AppRole and uses only the `changing-locks-app` policy. It:

1. Read non-sensitive runtime configuration from KV.
2. Request and renew a dynamic PostgreSQL credential.
3. Atomically replace and drain its database connection pool when credentials change.
4. Encrypt new application values through Transit using an application-level envelope that names
   the source cluster.
5. Request its serving certificate from PKI and reload it without dropping requests.

The frontend displays observable state and proof without receiving Vault credentials. See
[03_phase1_application.md](./03_phase1_application.md) for its operation and verification.
