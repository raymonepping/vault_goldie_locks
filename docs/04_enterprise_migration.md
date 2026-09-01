# Phase 2: Vault Enterprise migration landing zone

> Phase 2 is complete and the staged cutover has been implemented and executed. See
> [05_enterprise_cutover.md](./05_enterprise_cutover.md).

## Status and safety boundary

This phase introduces Vault Enterprise as a validated target without changing the active OSS trust
plane. The application continues to issue TLS certificates, database credentials, and Transit
operations through Vault OSS until the corresponding lock is deliberately cut over.

The target is the existing Vault Reference primary cluster:

| Setting | Value |
|---|---|
| Reference project | `/Users/raymon.epping/Documents/VSC/Personal/vault_reference` |
| Host write/admin endpoint | `http://127.0.0.1:8210` |
| Container write/admin endpoint | `http://vault-haproxy:8210` |
| Docker network | `vault-reference-net` |
| Enterprise namespace | `app-production` |
| Application role | `backend-app` |

Port `8210` is the Reference stack's leader-only HAProxy endpoint. Namespace creation and all
provisioning writes go through that endpoint rather than a specific Vault node.

## Provision the target

With Vault Reference and Goldie Locks running:

```bash
./scripts/provision-enterprise-target.sh
```

The script reads the Reference root token from `vault-1/init.txt` only for host-side provisioning.
It does not copy that token into this project. It creates or reconciles:

- the `app-production/` namespace;
- KV v2, Transit, PKI, and Database secrets engines;
- a namespace-local AppRole auth mount;
- `secret/changing-locks/config` with Enterprise target metadata;
- the non-exportable `transit/keys/customer-data` key;
- an Enterprise root issuer and `pki/roles/backend-app`;
- a PostgreSQL database configuration and dynamic `backend-app` role;
- the least-privilege `changing-locks-app` policy and AppRole.

Only two artifacts are written locally:

- `.secrets/vault-ent-approle.json` — namespace-scoped application bootstrap credentials;
- `.secrets/vault-ent-ca.pem` — public Enterprise CA certificate.

Repeated execution preserves a still-valid AppRole SecretID and does not recreate the Transit or
PKI keys. Dynamic test credentials are immediately revoked after verification.

## Dual-Vault application seam

The backend now configures two independent clients:

```text
vault-oss  -> http://vault-oss:8200             namespace root
vault-ent  -> http://vault-haproxy:8210         namespace app-production
```

Every Enterprise request, including AppRole login, carries `X-Vault-Namespace: app-production`.
The Enterprise client authenticates and reads the safe target configuration during backend startup,
but is not used for PKI, database, encryption, or decryption yet.

Safe readiness is exposed in `GET /api/status` under `trustPlanes.enterprise`. It can be refreshed
without changing traffic through:

```bash
curl -fsS -X POST http://127.0.0.1:8240/api/actions/validate-enterprise | jq
```

The status response includes the namespace, connection state, target environment, and token timing.
It never includes tokens, RoleIDs, SecretIDs, private keys, passwords, raw lease IDs, or KV secret
values.

The same proof is visible at <http://127.0.0.1:8240/#migration>. The migration workspace displays
OSS as the current authority, Enterprise as the staged target, the `app-production/` namespace,
and its four provisioned engines. **Validate connection** repeats namespace-scoped authentication
without switching an operational lock.

## Container networking

The backend joins both application networks. PostgreSQL also joins `vault-reference-net` with the
explicit alias `goldie-postgres`, allowing the Enterprise database plugin to reach it without
publishing PostgreSQL on the host:

```text
Goldie backend -> vault-haproxy:8210
Vault Enterprise -> goldie-postgres:5432
```

The external `vault-reference-net` must exist before Compose recreates the Goldie services. It is
owned by Vault Reference and is never created or removed by Goldie Locks.

## Cutover state machine

The remaining migration is deliberately gated per lock:

| Stage | OSS | Enterprise | Rollback available |
|---|---|---|---|
| Landing zone | Active | Connected/ready | Yes |
| PKI overlap | Serving + trusted | Issuing + trusted | Yes |
| Database swap | Pool drains, lease revoked | Active validated pool | Yes, issue fresh OSS lease |
| Transit dual-read | Old records decrypt | New writes encrypt | Yes |
| Transit migration | Legacy count decreases | Enterprise count increases | Yes |
| Retirement | Sealed/stopped | Sole authority | No automatic rollback |

### Lock 1: PKI

Add the Enterprise CA to the nginx trust bundle before asking Enterprise PKI for a backend
certificate. Live-reload the new certificate, retain both roots during the overlap, then remove the
OSS root only after continuous TLS verification.

### Lock 2: database

Request Enterprise credentials, create and validate a second PostgreSQL pool, atomically make it
active, drain the OSS pool, and revoke the OSS lease. The rejected old identity is the proof that
the old database lock no longer works.

### Lock 3: Transit

Switch new writes to the Enterprise `customer-data` key while preserving envelope-based dual reads.
A temporary migration worker performs OSS decrypt in memory, Enterprise encrypt in memory, and an
atomic database update. This is decrypt-and-encrypt between unrelated keys, not Transit `rewrap`.

Application ciphertext remains in PostgreSQL. Vault Enterprise stores and governs the Transit key;
it does not store the caller's ciphertext or plaintext.

## Final acceptance criteria

OSS may be retired only when all of these statements are true:

- Enterprise AppRole authentication succeeds inside `app-production/`.
- KV target metadata is readable only through the namespace-aware Enterprise client.
- The active certificate chains to the Enterprise issuer.
- The active PostgreSQL pool uses an Enterprise-issued identity and the old OSS identity fails.
- New records use `vault-transit://vault-ent/app-production/...` envelopes.
- The count of `vault-oss` envelopes is exactly zero.
- The temporary dual-trust migration identity has been revoked.
- Full CRUD, persistence, TLS, database rotation, Transit, and AirLock proofs pass after the application's OSS route is closed; OSS remains available for the reverse portability demonstration.
