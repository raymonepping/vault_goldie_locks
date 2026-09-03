# Changing the Locks — Goldie Locks

> *The application stays in the house. Vault changes the locks, replaces the keys, and invalidates
> the old ones. AirLock moves the valuables that cannot be regenerated.*

**Goldie Locks** is a localhost trust-migration laboratory. A continuously running CRUD application
moves between a Vault OSS root namespace and the `app-production/` namespace in an independent
Vault Enterprise cluster—and back again—without exporting non-exportable cryptographic keys,
without persisting migration plaintext, and without ever stopping Vault Enterprise.

---

## What this project proves

| Capability | How it moves |
|---|---|
| **PKI / TLS** | Overlapping CA bundle; new leaf issued and hot-reloaded in process |
| **Dynamic database credentials** | New pool validated, atomically swapped, old Vault lease revoked |
| **Transit encryption** | New-write switch; envelope-routed dual reads; in-memory decrypt-and-re-encrypt |
| **Application config (KV v2)** | Authority switched after all gates pass |
| **Static KV state** | AirLock: versioned transfer, immutable destination proof, explicit `runId` binding |
| **Migration control state** | Schema v4 mirrored to both Vaults; newest-timestamp bootstrap |

The full round-trip is demonstrable: OSS → Enterprise → OSS, with Vault Enterprise remaining
initialized, unsealed, and healthy throughout.

---

## Architecture

```text
Browser
  └─ http://127.0.0.1:8240 ──► nginx ──► Node.js HTTPS backend :3443
                                               ├─► PostgreSQL (ciphertext only)
                                               ├─► Vault OSS  :8220 (host) / :8200 (container)
                                               ├─► Vault Enterprise HAProxy :8210
                                               └─► AirLock service (no host port)
                                                       ├─► scoped OSS AppRoles
                                                       └─► scoped Enterprise AppRoles

Vault OSS root namespace  ◄─── schema-v4 state ───►  Enterprise app-production/
```

**Published ports (loopback only):**

| Port | Service |
|---:|---|
| `8220` | Vault OSS API and UI |
| `8240` | Goldie Locks frontend and proxied API |

The backend, PostgreSQL, AirLock, and all Vault cluster traffic have no host ports. Vault
Enterprise is reached through the shared external Docker network `vault-reference-net` at
`http://vault-haproxy:8210`.

---

## Prerequisites

- Docker with Compose support
- `bash`, `curl`, `jq`, `openssl`, Node.js ≥ 22, and the Vault CLI
- Vault Reference project at `../vault_reference`, running with:
  - Docker network `vault-reference-net` present
  - HAProxy reachable at `http://127.0.0.1:8210`

---

## Quick start

```bash
# Start/unseal Vault OSS, provision both Vault targets, and start the application
./scripts/start-vault-oss.sh
```

Open:

| URL | Purpose |
|---|---|
| <http://127.0.0.1:8240/> | Goldie Locks application |
| <http://127.0.0.1:8240/#migration> | Migration workspace |
| <http://127.0.0.1:8220/ui> | Vault OSS UI |
| <https://localhost:8443/> | Vault Reference home |

`start-vault-oss.sh` generates local bootstrap material under `.secrets/` (gitignored),
initializes or unseals Vault OSS, provisions both Vault targets, rotates their AppRole credentials,
and starts the application. Enterprise provisioning is idempotent and scopes every resource to
`app-production/`.

AppRole Secret IDs are reusable for 24 hours while their issued tokens remain short-lived. The
`vault-approle-rotator` service rotates and verifies all OSS and Enterprise application credentials
every 12 hours. It authenticates with dedicated 24-hour bootstrap Secret IDs whose policies can
only read AppRole role IDs and issue new Secret IDs. Each cycle also rotates those two bootstrap
credentials, and neither Vault root token is mounted in the container. To perform an immediate
operator-side recovery rotation:

```bash
./scripts/rotate-approle-credentials.sh
```

---

## Verify the baseline

```bash
./scripts/verify-vault-oss.sh           # Trust primitives and principal capabilities
./scripts/verify-airlock-policies.sh    # AirLock identity separation on both Vaults
./scripts/verify-airlock.sh             # Transfer integrity, version mapping, immutable proof
./scripts/verify-app.sh                 # CRUD, Transit routing, pool rotation, TLS reload
```

`GET http://127.0.0.1:8240/api/status` is authoritative for the current active authority.

---

## Migrate to Enterprise

Open `http://127.0.0.1:8240/#migration` and execute each gate in order:

1. **Validate Enterprise connection** — authenticate namespace-scoped identities.
2. **Cut over PKI** — issue Enterprise certificate; hot-reload TLS context in process.
3. **Cut over database** — validate new pool, atomic swap, revoke OSS lease.
4. **Switch Transit writes** — new records encrypt through Enterprise immediately.
5. **Migrate records** — batch re-encrypt OSS envelopes until the OSS count is zero.
6. **Run AirLock** — choose `Current only` or `All versions`; review the value-free receipt and
   version mappings; explicitly select the returned `runId`.
7. **Activate Enterprise KV** — the backend binds only the exact selected proof `runId`.
8. **Retire OSS application client** — disables only this application's OSS runtime route.

Every action has server-enforced prerequisites. Vault OSS itself is **not** stopped or sealed;
it remains available for the reverse demonstration.

---

## Return to OSS

Run the complete idempotent reverse workflow:

```bash
./scripts/reset-migration-demo.sh
```

Or use the reverse controls in `/#migration` (same gate order, opposite direction).

The return path reactivates OSS trust, replaces PKI and database authority, switches Transit writes
back, re-encrypts all Enterprise envelopes, runs reverse AirLock, binds a fresh reverse-direction
proof, and deactivates only the Goldie Locks Enterprise application client. Vault Enterprise,
`app-production/`, its engines, and its data remain online and unchanged.

---

## The three locks and AirLock

### Lock 1 — PKI / TLS

Both CA roots are installed in the nginx trust bundle before cutover. A new leaf certificate is
issued by the target Vault, validated, and loaded with Node's in-process TLS context reload. The
backend process is never restarted for certificate rotation.

### Lock 2 — Dynamic database identity

The target Vault issues a fresh PostgreSQL identity. The backend opens and validates a new pool,
atomically makes it active, drains the previous pool, and revokes the previous Vault lease.
PostgreSQL credentials are never permanent; every identity is Vault-managed and short-lived.

### Lock 3 — Transit encryption

The two `customer-data` keys are intentionally independent and non-exportable. Records are stored
with an unambiguous envelope:

```text
vault-transit://<cluster>/<namespace>/<key>/vault:vN:<ciphertext>
```

New writes switch immediately; existing records are decrypted through the source Vault and
encrypted through the target Vault entirely in process memory. Plaintext is never written to
PostgreSQL, disk, logs, or migration evidence.

### AirLock — Static KV migration

Static KV values at `secret/changing-locks/static/**` cannot be regenerated. AirLock moves them
with separate short-lived reader, writer, verifier, and create-only attestor identities. Each
successful run produces an immutable proof artifact at:

```text
secret/changing-locks/airlock-proof/<runId>
```

KV authority cutover requires submitting the exact `runId`; the backend reads the artifact from
the destination Vault and re-checks every source version for freshness before activating.

---

## AirLock security model

AirLock is a private hardened service. Its plaintext boundary:

- One path/version at a time in an ephemeral worker heap.
- No payload files, environment variables, CLI arguments, stdout, stderr, or telemetry.
- No persistent volumes; read-only root filesystem; bounded `noexec`/`nosuid` tmpfs.
- Core dumps disabled; PID limit 64; all Linux capabilities dropped; `no-new-privileges`.
- Every AirLock token revoked in a `finally` block; worker exits after evidence is returned.

The proof contains only paths, version mappings, counts, timestamps, Boolean outcomes, and Vault
audit request IDs—**no values, no HMACs**. Node.js cannot guarantee heap zeroization; the
project claims short lifetimes, practical mutable-buffer overwrite, and absence of persistent
secret-bearing output.

Runtime application identities cannot access `secret/changing-locks/static/**`, migration state,
or proof paths. AirLock credentials are mounted only in the private AirLock container.

---

## Project layout

```text
.
├── app/
│   ├── backend/        API, Vault clients, migration controller, private AirLock service
│   └── frontend/       nginx and operator web interface
├── config/
│   ├── postgres/       Database schema (001-schema.sql)
│   └── vault-oss/      Vault OSS server configuration (config.hcl)
├── scripts/            Start, provision, reset, and verification automation
├── docs/               Canonical specification, phase guides, security model, runbook, API ref
├── input/              Historical research input and adopted decision records
├── prompts/            Reusable implementation and review prompts
└── .secrets/           Generated local bootstrap material — gitignored, never documentation input
```

Start reading at [docs/README.md](./docs/README.md).

---

## Important boundaries

- **Localhost only.** The operator API is unauthenticated on port `8240` (loopback). Do not
  expose it to a shared network without authentication, authorization, and CSRF protection.
- **Backend controller boundary.** Migration-controller credentials live in the backend process.
  Full backend process compromise is inside the controller trust boundary; a stolen runtime
  application token is much narrower.
- **No cross-cluster `rewrap`.** Independent Transit keys require decrypt-and-re-encrypt. The
  project never claims `rewrap` works across clusters.
- **Destroyed KV versions are irrecoverable.** Soft-deleted versions are represented without
  values; destroyed versions are reported and cannot be migrated.
- **Enterprise is never retired.** Every workflow deactivates only this application's client.
  Vault Enterprise nodes, the `app-production/` namespace, engines, and data are never modified.
- **Not implemented:** Control Groups, Sentinel, quotas, HSM-backed keys, replication, Vault
  Agent, auto-unseal, observability stacks, or continuous load testing.

---

## Troubleshooting and shutdown

See [docs/09_operator_runbook.md](./docs/09_operator_runbook.md) for recovery procedures,
including expired AppRole SecretIDs, frontend connectivity issues, and divergent KV history.

Normal shutdown (stops only Goldie Locks containers):

```bash
docker compose stop frontend backend airlock vault-oss postgres
```

Do **not** stop or alter the Vault Reference Enterprise stack as part of this project's cleanup.
