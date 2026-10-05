# API reference

The browser reaches these endpoints through nginx at `http://127.0.0.1:8240`. Responses use JSON
and `Cache-Control: no-store`. Migration precondition failures return HTTP 409 with a safe reason.

## Health and status

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/health` | Backend liveness |
| GET | `/api/status` | Safe runtime authority, proof reference, counters, PKI and DB status |

`/api/status` is authoritative for current state. It never returns Vault bootstrap credentials,
database passwords, raw leases, private keys, static KV values, or HMACs.

## Protected application records

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/items` | List and intentionally decrypt local demo records |
| POST | `/api/items` | Transit-encrypt and create a record |
| PUT | `/api/items/:id` | Re-encrypt and update a record |
| DELETE | `/api/items/:id` | Delete a record |

Write body:

```json
{ "name": "Customer record", "value": "secret value" }
```

The item-read API intentionally returns plaintext for the local demo UI. Status, proof, logs, and
PostgreSQL do not.

## Runtime actions

| Method | Path | Purpose |
|---|---|---|
| POST | `/api/actions/rotate-database` | Validate new pool, swap, drain, revoke old lease |
| POST | `/api/actions/renew-certificate` | Issue and reload active-authority TLS certificate |
| POST | `/api/actions/test-transit` | Ephemeral encrypt/decrypt proof without persistence |
| POST | `/api/actions/validate-enterprise` | Authenticate and validate Enterprise namespace config |

Use `{}` as the request body.

## AirLock

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/airlock/inventory?direction=to-enterprise` | Value-free source inventory |
| POST | `/api/airlock/push` | Transfer and attest static KV versions |

Push body:

```json
{
  "direction": "to-enterprise",
  "history": "all",
  "paths": ["changing-locks/static/customer-api"]
}
```

`paths` is optional; every supplied path must remain below `changing-locks/static/`. `history` is
`current` or `all`. The result includes a `runId`, version mappings, counts, Boolean verification,
and audit request IDs, but no values or HMACs.

## Forward migration

| Method | Path | Gate |
|---|---|---|
| POST | `/api/migration/cutover-pki` | Enterprise target authenticated |
| POST | `/api/migration/cutover-database` | PKI on Enterprise |
| POST | `/api/migration/cutover-transit` | Database on Enterprise |
| POST | `/api/migration/migrate-records` | Transit writes on Enterprise |
| POST | `/api/migration/cutover-kv` | Zero OSS envelopes and exact fresh forward proof |
| POST | `/api/migration/retire-oss` | All authorities on Enterprise and zero OSS envelopes |

Record migration body:

```json
{ "batchSize": 25 }
```

KV cutover body:

```json
{ "airlockRunId": "immutable-proof-uuid" }
```

## Reverse migration

| Method | Path | Gate |
|---|---|---|
| POST | `/api/migration/reverse/reactivate-oss` | OSS credentials available |
| POST | `/api/migration/reverse/cutover-pki` | OSS active |
| POST | `/api/migration/reverse/cutover-database` | PKI on OSS |
| POST | `/api/migration/reverse/cutover-transit` | Database on OSS |
| POST | `/api/migration/reverse/migrate-records` | Transit writes on OSS |
| POST | `/api/migration/reverse/cutover-kv` | Zero Enterprise envelopes and exact reverse proof |
| POST | `/api/migration/reverse/disable-enterprise-client` | All authorities on OSS and zero Enterprise envelopes |

Reverse record and KV bodies use the same shapes as their forward equivalents.

## Internal AirLock API

The AirLock service listens only on the `gold-internal` Podman network at `http://airlock:3555`. It has no host port.
Requests require the private `x-airlock-control-token`; the token is read from a mounted file and
must never be sent to the browser. Internal endpoints are `/health`, `/status`, `/inventory`,
`/push`, and `/verify-proof`.
