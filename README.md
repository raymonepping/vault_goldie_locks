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
  └─ http://127.0.0.1:8240 ──► frontend (nginx) ──► backend HTTPS :3443
                                                       ├─► PostgreSQL (ciphertext only)
                                                       ├─► vault-oss  https://vault-oss:8200   Vault Community
                                                       ├─► vault-ent  https://vault-ent:8200   Vault Enterprise, app-production/
                                                       └─► AirLock (no host port)
                                                              ├─► 4 scoped OSS AppRoles
                                                              └─► 4 scoped Enterprise AppRoles

vault-oss ─┐ Transit auto-unseal (own key, own token, own seal agent)
vault-ent ─┴─► vault-s (Shamir 1/1; keys autounseal-oss, autounseal-ent)

gold-oss-rotator, gold-ent-rotator  keep the 12 application secret-ids valid
gold-seal-rotator + 2 seal agents   keep both nodes' Transit seal tokens valid
```

Everything runs on Podman, one compose project per stack (`seal`, `oss`, `ent`, `data`, `app`) on
the network `gold-internal`, driven by `make` and configured by Terraform. The stack is
self-contained: it needs no other project to be running. See
[compose/README.md](./compose/README.md) for stacks and persistence and
[DESIGN.md](./DESIGN.md) for the UI's design system.

**Published ports (loopback only, defaults in `config/defaults.env`):**

| Port | Service |
|---:|---|
| `8220` | Vault OSS API and UI (TLS, lab CA) |
| `8230` | Vault Enterprise API and UI (TLS, lab CA) |
| `8229` | vault-s, the seal server (TLS, lab CA) |
| `8240` | Goldie Locks frontend and proxied API |

The backend, PostgreSQL, AirLock and the rotators have no host ports. Every Vault listener is TLS
1.3 with a certificate from the lab CA (`make gen-certs`); nothing skips verification. `make trust`
(sudo) trusts the lab CA in the macOS keychain so both Vault UIs open without a warning.

---

## Prerequisites

- Podman with a running machine (`podman machine start`) and `podman compose`
- `bash`, `curl`, `jq`, `openssl`, `terraform` ≥ 1.5, the Vault CLI; Node.js ≥ 22 for the tests
- A Vault Enterprise licence (`.hclic`)

`make check` verifies all of it.

---

## Quick start

```bash
make env-init
make license LICENSE_FILE=/path/to/vault.hclic   # without LICENSE_FILE: imported once from ../vault_reference/.env
make bootstrap                                   # from zero to verified; idempotent
```

Then `make up` / `make down` day to day, `make help` for everything else.

Open:

| URL | Purpose |
|---|---|
| <http://127.0.0.1:8240/> | Goldie Locks application |
| <http://127.0.0.1:8240/#migration> | Migration workspace |
| <https://localhost:8220/ui> | Vault OSS UI |
| <https://localhost:8230/ui> | Vault Enterprise UI (namespace `app-production`) |

### Machine identities

No person and no `.env` hands the application a Vault credential. The only credentials handed over
are the three rotators' own (`make rotator-bootstrap`, `secret_id_ttl = 0`, bound to the
`gold-internal` subnet). Everything else is issued and rotated by machines, on Vault's own answer:

| Identity | Lifetime | Kept valid by | Mounted only into |
|---|---|---|---|
| `backend-app`, `migration-controller` (OSS + Enterprise) | secret-id 24h | `gold-oss-rotator`, `gold-ent-rotator` | backend |
| `airlock-reader/-writer/-verifier/-attestor` (OSS + Enterprise) | secret-id 24h, tokens 10m | the same rotators | AirLock |
| `seal-oss`, `seal-ent` on vault-s | secret-id 90d, periodic token 24h | `gold-seal-rotator` + one Vault Agent per node | vault-oss / vault-ent (sink volume) |

A rotator checks every 60s, replaces a secret-id when Vault reports less than a third of its life
left (or no longer recognises it) and destroys the one it replaced. The backend and AirLock read
role-id and secret-id from disk at every login, so a rotation never restarts anything. A node reads
its seal token at start: the agent's token first, the bootstrap fallback only if vault-s rejects it.

```bash
make agents-status        # every identity: secret-id expiry, last rotation, seal tokens
make rotation-test        # breaks credentials on purpose (5 cases); every one heals
```

### Application container images

The backend, frontend, and isolated AirLock service are three independently tagged images, built
with Podman (`--format docker`, so their healthchecks survive):

```bash
make app-build                  # localhost/vault-goldie-locks-{backend,airlock,frontend}:latest
```

To publish, authenticate (`podman login`) and choose a namespaced prefix and an immutable tag:

```bash
GOLDIE_IMAGE_PREFIX=docker.io/raymonepping/vault-goldie-locks GOLDIE_IMAGE_TAG=v1.1.0 \
  make images ACTION=build-and-push

GOLDIE_IMAGE_PREFIX=ghcr.io/raymonepping/vault-goldie-locks GOLDIE_IMAGE_TAG=v1.1.0 \
  make images ACTION=build-and-push
```

The app stack uses the same variables, so a host that should pull rather than build runs
`GOLDIE_IMAGE_PREFIX=… GOLDIE_IMAGE_TAG=… make app-up`.

---

## Verify the baseline

```bash
make verify          # vault, database, identity, app — includes the four scripts below
make verify-app      # CRUD, Transit routing, pool rotation, TLS reload
make verify-airlock  # transfer integrity, version mapping, immutable proof
make doctor          # what is wrong, and which make target fixes it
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
make migrate-back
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
├── Makefile            Every operation (make help)
├── DESIGN.md           Daylight Glass, the UI's design system
├── app/
│   ├── backend/        API, Vault clients, migration controller, private AirLock service
│   └── frontend/       nginx and operator web interface
├── compose/            One Podman compose project per stack; common rotator and agent
├── config/defaults.env Image pins, ports, names (override in .env)
├── postgres/init/      Schema and Vault's two management roles
├── terraform/          vault-seal, vault-oss, vault-ent roots; modules/goldie-target
├── vault/              Node configs (HCL) and the seal policies
├── vault-tls/          Lab CA chain and listener certificate (make gen-certs)
├── scripts/            What make runs: bootstrap, seal, Terraform, rotation, verification
├── docs/               Specification, phase guides, security model, runbook, API ref, STATE.md
├── input/              Historical research input and adopted decision records
├── prompts/            Reusable prompts; prompts/podman/ is the Podman + Terraform migration
└── .secrets/           Generated local material — gitignored, never documentation input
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
- **Single-node clusters.** Each Vault is one Raft node; the demo is about trust migration, not
  HA. A second node needs only its own config with a `retry_join`.
- **Not implemented:** Control Groups, Sentinel, quotas, HSM-backed keys, replication,
  observability stacks, or continuous load testing.

---

## Troubleshooting and shutdown

Start with `make doctor`. See [docs/09_operator_runbook.md](./docs/09_operator_runbook.md) for
recovery procedures, including refused AppRole logins, a revoked seal token, frontend connectivity,
and divergent KV history.

```bash
make down                         # stop everything; containers and volumes are kept
make backup                       # Raft snapshots of all three nodes, pg_dump, .secrets tar
CONFIRM=DELETE make clean-slate   # remove containers and volumes (backs up first)
```
