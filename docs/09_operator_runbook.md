# Operator runbook

Everything runs on Podman through `make` (`make help` lists every target). The stack is
self-contained: Vault OSS, Vault Enterprise and the seal server vault-s all belong to this
repository. Nothing here starts, stops or reads `vault_reference`.

## Prerequisites

- macOS with a running Podman machine (`podman machine start`), or Linux with Podman;
  `podman compose` (Docker Compose v2 provider)
- `bash`, `curl`, `jq`, `openssl`, `terraform` ≥ 1.5, the Vault CLI, Node.js ≥ 22 (tests only)
- A Vault Enterprise licence file (`make license LICENSE_FILE=<path>`)

`make check` verifies all of it, including the Podman VM's clock.

## First run

```bash
make env-init
make license LICENSE_FILE=/path/to/vault.hclic   # or, once, from ../vault_reference/.env
make bootstrap
```

`make bootstrap` is idempotent: lab CA and listener certificate, vault-s / vault-oss / vault-ent
(init, Transit auto-unseal), PostgreSQL, the three Terraform roots, the PKI trust bundle, the KV
seed, root rotation of both database connections, the seal plane identities, the app, and
`make verify`.

Open (`make open` prints them):

- Application: <http://127.0.0.1:8240/>
- Migration workspace: <http://127.0.0.1:8240/#migration>
- Vault OSS UI: <https://localhost:8220/ui>
- Vault Enterprise UI: <https://localhost:8230/ui> (namespace `app-production`)

The Vault UIs use the lab CA (`vault-tls/ca-chain.pem`). `make trust` (sudo) adds it to the macOS
System keychain, `make trust-status` checks both UIs, `make untrust` removes it; the CLI and every container verify it. `make vault-login NODE=oss|ent|seal` prints the
`export` line for the Vault CLI.

## Daily

```bash
make up        # vault-s, unseal, seal agents, both clusters, PostgreSQL, app
make down      # stop everything; containers and volumes are kept
make status    # containers
make doctor    # what is wrong, and which make target fixes it
```

## Establish baseline evidence

```bash
make verify            # sections: vault, database, identity, app
make agents-status     # every machine identity: secret-id expiry, last rotation, seal tokens
```

Use `GET /api/status` rather than documentation prose to determine the active authority.

## Forward migration in the UI

Open `#migration` and execute enabled actions in order:

1. Validate Enterprise connection.
2. Cut over PKI.
3. Cut over database.
4. Switch Transit writes.
5. Migrate record batches until OSS count is zero.
6. Select `All versions` or `Current only`, then push through AirLock.
7. Activate Enterprise KV. The frontend submits the exact selected proof `runId`.
8. Retire the OSS application client.

Do not manually edit the migration state or proof KV paths.

## Return to OSS

The complete idempotent reverse workflow is automated:

```bash
make migrate-back
```

It reactivates OSS, replaces PKI and database trust, returns Transit writes and records, runs reverse
AirLock, binds the exact proof to KV cutover, and deactivates only the Enterprise application client.
Then `make verify`.

## Restart proof

```bash
podman restart gold-backend && make verify-app
make down && make up && make verify
```

The backend must recover schema-v4 state from Vault and restore the correct PKI, database, Transit,
KV, and client activation state.

## Machine identities

| Identity | Kept valid by | Consumed by |
| --- | --- | --- |
| 6 AppRoles on vault-oss (backend-app, migration-controller, airlock-reader/-writer/-verifier/-attestor) | `gold-oss-rotator` | backend (2), AirLock (4) |
| The same 6 in vault-ent's `app-production/` | `gold-ent-rotator` | backend (2), AirLock (4) |
| `seal-oss`, `seal-ent` on vault-s | `gold-seal-rotator` | `gold-seal-agent-oss` / `-ent` → Transit seal token of vault-oss / vault-ent |
| The three rotators' own AppRoles | `make rotator-bootstrap` (the only hand-over) | the rotators |

Application secret-ids live 24h; the rotators check every 60s and replace one when Vault reports
less than a third of its life left, or no longer recognises it, and destroy the one they replaced.
The backend and AirLock read role-id and secret-id from disk at every login, so nothing restarts.

```bash
make rotate-now CLUSTER=oss ROLE=backend-app    # replace one secret-id now
make agents-recover                              # a rotator's own credential is gone
make seal-token-status                           # the seal token each running node holds
make vault-recreate NODE=ent                     # move a node onto its seal agent's fresh token
make rotation-test                               # break credentials on purpose; every case heals
```

## Inspect without revealing secrets

```bash
curl -fsS http://127.0.0.1:8240/api/status | jq
make status
podman logs gold-backend
podman logs gold-airlock
```

Never print `.secrets/*`, Vault tokens, secret-ids, database credentials, Transit
plaintext/ciphertext payloads, or private keys into screenshots, tickets, or shell history.

## Common recovery cases

Start with `make doctor`: every finding names its fix.

### Frontend says Connecting

```bash
make status
podman logs --tail 120 gold-backend
curl -fsS http://127.0.0.1:8240/api/health
```

If an externally revoked or expired dynamic database credential is active, the next query rotates
the pool once. A manual safe retry is:

```bash
curl -fsS -X POST http://127.0.0.1:8240/api/actions/rotate-database \
  -H 'content-type: application/json' --data '{}'
```

### After the Mac slept

vault-s is sealed after a Podman machine restart, and the VM clock can lag the host (tokens and
leases then look expired). `make clock-sync && make up`.

### Enterprise target unavailable

```bash
make vault-status            # is vault-ent running and unsealed?
make seal-token-status       # can it still unseal after a restart?
make license-status          # is the licence there?
```

`make vault-up` brings it back; a rejected seal token needs `make vault-recreate NODE=ent`.

### AppRole login refused

A secret-id that Vault no longer accepts is replaced by its rotator within 60s. Vault locks a
role-id for 30s after 5 failed logins (`vault read sys/locked-users`); the backend retries on its own.
If a rotator itself cannot log in: `make agents-recover`.

### AirLock proof missing or stale

Run AirLock again in the desired direction. Never copy a proof body into migration state. The new
run creates a new immutable `runId`; use that exact ID for KV cutover.

### Destination KV history diverges

AirLock intentionally refuses the transfer. Inspect value-free inventories and decide which trust
plane is authoritative. Do not delete or overwrite Enterprise history through automation merely to
make the demo pass.

## Shutdown and reset

```bash
make down                          # stop; containers and volumes are kept
make backup                        # Raft snapshots of all three nodes, pg_dump, .secrets tar
CONFIRM=DELETE make clean-slate    # remove containers and volumes (backs up first), then make bootstrap
```
