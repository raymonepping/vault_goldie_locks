# Changing the Locks

A working Vault trust-migration laboratory: keep one application running while its PKI, dynamic
database credentials, Transit encryption, and static KV authority move from Vault OSS to an
independent Vault Enterprise namespace—and back again.

The project proves application portability without exporting cryptographic keys and without ever
retiring or harming Vault Enterprise.

## What is implemented

- Vault OSS baseline on the conflict-free host port `8220`.
- A local CRUD application with nginx, a Node.js HTTPS backend, and PostgreSQL.
- AppRole authentication, non-exportable Transit encryption, Vault-issued TLS, and dynamic database
  credentials on both trust planes.
- An Enterprise target isolated in the Vault Reference `app-production/` namespace.
- Gated, restart-safe forward and reverse migration with schema-v4 state mirrored to both Vaults.
- Envelope-routed dual reads and bounded decrypt/re-encrypt record migration.
- Vault AirLock for current or complete recoverable KV-v2 history, explicit version mapping, and
  immutable destination proofs.
- A wide operator frontend with dedicated Overview, Three Locks, Protected Records, Activity, and
  Migration workspaces, including a live AirLock architecture and evidence chamber.

## Architecture

```text
Browser
  `- http://127.0.0.1:8240 -> nginx -> private HTTPS backend
                                         |-> PostgreSQL (ciphertext)
                                         |-> Vault OSS :8200 (host :8220)
                                         |-> Vault Enterprise HAProxy :8210
                                         `-> private AirLock service
                                                |-> scoped OSS AppRoles
                                                `-> scoped Enterprise AppRoles

Vault OSS root namespace  <------ schema-v4 state ------>  Enterprise app-production/
```

Only ports 8220 and 8240 are published by this project, both on loopback. The backend, database,
AirLock, and Vault cluster traffic are private. Vault Reference is a separate, pre-existing stack.

## Prerequisites

- Docker with Compose support
- Bash, curl, jq, OpenSSL, Node.js, and the Vault CLI
- Vault Reference at `../vault_reference`, running with Docker network `vault-reference-net` and
  HAProxy reachable at `http://127.0.0.1:8210`

## Quick start

From this repository root:

```bash
./scripts/start-vault-oss.sh
./scripts/provision-enterprise-target.sh
docker compose up -d --build airlock backend frontend
```

Open:

- Application: <http://127.0.0.1:8240/>
- Migration workspace: <http://127.0.0.1:8240/#migration>
- Vault OSS UI: <http://127.0.0.1:8220/ui>
- Vault Reference home: <https://localhost:8443/>

`start-vault-oss.sh` creates local bootstrap material under ignored `.secrets/`, initializes or
unseals OSS, provisions the baseline, and starts the application. Enterprise provisioning is
idempotent and scopes resources to `app-production/`.

## Verify the baseline

```bash
./scripts/verify-vault-oss.sh
./scripts/verify-airlock-policies.sh
./scripts/verify-airlock.sh
./scripts/verify-app.sh
```

The verifiers cover trust primitives, authorization separation, AirLock transfer/proof integrity,
CRUD with encrypted persistence, Transit routing, database pool rotation and lease revocation, and
in-process TLS reload. `GET http://127.0.0.1:8240/api/status` is authoritative for current state.

## Migrate to Enterprise

In `/#migration`:

1. Validate the Enterprise connection.
2. Move PKI, then the database pool.
3. Switch Transit writes and migrate all OSS record envelopes.
4. Run AirLock in `current` or `all` history mode.
5. Review its value-free inventory, version mappings, and immutable receipt; explicitly select the
   exact proof `runId` returned by that run.
6. Activate Enterprise KV with that proof.
7. Deactivate the OSS application client.

Every action has server-enforced prerequisites. Static KV values are populated into Enterprise;
`all` mode replays all recoverable source versions and records authoritative version mappings.

## Return to OSS

Use the reverse controls in `/#migration`, or run the complete idempotent return workflow:

```bash
./scripts/reset-migration-demo.sh
```

The reverse path creates fresh OSS trust, returns record and static KV authority, and deactivates
only Goldie Locks' Enterprise client. Vault Enterprise, `app-production/`, its engines, and its data
remain online and unchanged.

## AirLock security model

AirLock is a private, hardened service with separate short-lived reader, writer, verifier, and
create-only proof-attestor identities on each Vault. It can access only
`secret/changing-locks/static/**`. Runtime application identities cannot access that subtree,
migration state, or proofs.

Plaintext necessarily exists briefly in the AirLock worker heap. It is never intentionally stored,
logged, displayed, or used as evidence. JavaScript cannot guarantee immediate heap zeroization.
KV cutover trusts only a fresh immutable proof re-read from the destination Vault by exact `runId`.

## Project layout

| Path | Purpose |
|---|---|
| `app/backend/` | API, Vault clients, migration controller, and private AirLock service |
| `app/frontend/` | nginx and the operator web interface |
| `config/` | Vault, PostgreSQL, policies, and provisioning configuration |
| `scripts/` | Start, provision, reset, and verification automation |
| `docs/` | Canonical specification, phase guides, security model, runbook, and API reference |
| `input/` | Historical research input and adopted decision records |
| `prompts/` | Reusable implementation and review prompts |
| `.secrets/` | Generated local bootstrap material; ignored and never documentation input |

Start with [the documentation index](./docs/README.md), then read the
[specification](./docs/01_spec.md), [security model](./docs/08_security_model.md), and
[operator runbook](./docs/09_operator_runbook.md).

## Important boundaries

- This is a localhost demonstration. The operator API is not authenticated; do not expose it to a
  shared network without authentication, authorization, and CSRF protection.
- The backend holds separate migration-controller credentials, so full backend process compromise
  is inside the controller trust boundary. A stolen runtime application token is much narrower.
- Independent Transit keys cannot use cross-cluster `rewrap`; migration uses controlled
  decrypt/re-encrypt.
- Destroyed KV-v2 versions cannot be recovered. Soft-deleted versions can be represented without
  inventing a value.
- Namespaces are demonstrated. Control Groups, Sentinel, quotas, HSM integration, replication,
  Vault Agent, auto-unseal, observability stacks, and continuous load testing are not implemented.

## Troubleshooting and shutdown

See [the operator runbook](./docs/09_operator_runbook.md) for recovery procedures. For a normal
Goldie Locks shutdown:

```bash
docker compose stop frontend backend airlock vault-oss postgres
```

Do not stop or alter the Vault Reference Enterprise stack as part of this project's cleanup.
