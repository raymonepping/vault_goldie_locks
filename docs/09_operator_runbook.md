# Operator runbook

## Prerequisites

- macOS or Linux with Docker Compose
- `bash`, `curl`, `jq`, `openssl`, Node.js, and the Vault CLI
- Running Vault Reference project at `../vault_reference`
- External Docker network `vault-reference-net`
- Enterprise HAProxy endpoint reachable at `http://127.0.0.1:8210`

## Start or recover the OSS baseline

```bash
./scripts/start-vault-oss.sh
```

This generates missing local secrets, starts PostgreSQL and Vault OSS, initializes/unseals OSS,
provisions policies and AppRoles, and builds AirLock, backend, and frontend.

If Enterprise credentials have expired or its namespace has not been provisioned:

```bash
./scripts/provision-enterprise-target.sh
docker compose up -d --build airlock backend frontend
```

Open:

- Application: <http://127.0.0.1:8240/>
- Vault OSS UI: <http://127.0.0.1:8220/ui>
- Migration workspace: <http://127.0.0.1:8240/#migration>
- Vault Reference home: <https://localhost:8443/>

## Establish baseline evidence

```bash
./scripts/verify-vault-oss.sh
./scripts/verify-airlock-policies.sh
./scripts/verify-app.sh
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
./scripts/reset-migration-demo.sh
```

It reactivates OSS, replaces PKI and database trust, returns Transit writes and records, runs reverse
AirLock, binds the exact proof to KV cutover, and deactivates only the Enterprise application client.

Verify:

```bash
./scripts/verify-airlock-policies.sh
./scripts/verify-airlock.sh
./scripts/verify-app.sh
```

## Restart proof

```bash
docker compose restart backend frontend
./scripts/verify-app.sh
```

The backend must recover schema-v4 state from Vault and restore the correct PKI, database, Transit,
KV, and client activation state.

## Inspect without revealing secrets

```bash
curl -fsS http://127.0.0.1:8240/api/status | jq
docker ps --filter name=vault-goldie-locks
docker logs vault-goldie-locks-backend
docker logs vault-goldie-locks-airlock
```

Never print `.secrets/*`, Vault tokens, database credentials, Transit plaintext/ciphertext payloads,
or private keys into screenshots, tickets, or shell history.

## Common recovery cases

### Frontend says Connecting

```bash
docker ps --filter name=vault-goldie-locks
docker logs --tail 120 vault-goldie-locks-backend
curl -fsS http://127.0.0.1:8240/api/health
```

If an externally expired dynamic database credential is active, the query retry performs one pool
rotation. A manual safe retry is:

```bash
curl -fsS -X POST http://127.0.0.1:8240/api/actions/rotate-database \
  -H 'content-type: application/json' --data '{}'
```

### Enterprise target unavailable

Confirm the reference stack and HAProxy, then rerun:

```bash
./scripts/provision-enterprise-target.sh
docker compose restart airlock backend frontend
```

### AirLock proof missing or stale

Run AirLock again in the desired direction. Never copy a proof body into migration state. The new
run creates a new immutable `runId`; use that exact ID for KV cutover.

### Destination KV history diverges

AirLock intentionally refuses the transfer. Inspect value-free inventories and decide which trust
plane is authoritative. Do not delete or overwrite Enterprise history through automation merely to
make the demo pass.

### AppRole SecretID expired

Rerun OSS initialization and Enterprise provisioning, then recreate the application tier:

```bash
./scripts/init-vault-oss.sh
./scripts/provision-enterprise-target.sh
docker compose up -d --force-recreate airlock backend frontend
```

## Shutdown

Normal local shutdown:

```bash
docker compose stop frontend backend airlock vault-oss postgres
```

Do not stop or alter the Vault Reference Enterprise stack as part of Goldie Locks cleanup.
