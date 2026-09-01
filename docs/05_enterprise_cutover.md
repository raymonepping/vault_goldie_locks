# Phase 3: operational Enterprise cutover

## Forward cutover proof

The staged migration was executed successfully and verified with Vault Enterprise as the sole
runtime trust authority inside `app-production/`. It was subsequently reversed through the real
cryptographic exit path. The current state is OSS-active; see
[06_bidirectional_portability.md](./06_bidirectional_portability.md).

| Primitive | Current authority | Proof |
|---|---|---|
| Application configuration | Enterprise KV | `environment=enterprise-target`, `active_vault=enterprise` |
| Backend TLS | Enterprise PKI | Issuer is `Changing the Locks Enterprise Root CA` |
| PostgreSQL pool | Enterprise Database Secrets | Active identity is displayed as `v-ent-backend-…`; OSS identity was revoked |
| New encryption | Enterprise Transit | Envelope is `vault-transit://vault-ent/app-production/customer-data/...` |
| Stored ciphertext | Enterprise Transit | Legacy OSS envelope count is zero |
| OSS application route | Retired | OSS client is disabled in the running backend and after restart |

Vault OSS itself remains running as a local infrastructure component. **Retire OSS client** closes
the application's runtime route; it does not seal or delete the OSS server. This distinction keeps
the demonstration recoverable while proving that the application no longer needs OSS.

## Frontend cutover workspace

Open <http://127.0.0.1:8240/#migration>. The seven controls are backed by real operations and are
unlocked only when their prerequisites pass:

1. **Move PKI lock** issues a certificate from Enterprise and replaces the in-process TLS context.
2. **Move database lock** validates an Enterprise-issued PostgreSQL pool, swaps it in, drains the
   OSS pool, and revokes the old lease.
3. **Switch Transit writes** changes new record encryption to the Enterprise key while retaining
   envelope-routed reads from both clusters.
4. **Migrate protected records** processes up to 25 OSS envelopes per action. Plaintext exists only
   between the OSS decrypt response and Enterprise encrypt request in process memory.
5. **AirLock static KV state** copies the current value or all recoverable KV-v2 versions through
   separate short-lived reader, writer, and verifier identities without persistent plaintext.
6. **Move KV authority** activates Enterprise application configuration only after the legacy
   ciphertext count reaches zero and AirLock has produced a fresh verified proof.
7. **Retire OSS application access** disables the backend's OSS client after all four authorities
   and all ciphertexts have moved.

The transition state is persisted at:

```text
app-production/secret/changing-locks/migration
```

It is loaded before certificate or database bootstrap, so a backend restart resumes directly with
the correct authority. No browser state is trusted for migration decisions.

## Backend cutover API

| Method | Path | Gate |
|---|---|---|
| `POST` | `/api/migration/cutover-pki` | Enterprise authenticated |
| `POST` | `/api/migration/cutover-database` | PKI on Enterprise |
| `POST` | `/api/migration/cutover-transit` | Database on Enterprise |
| `POST` | `/api/migration/migrate-records` | Transit writes on Enterprise |
| `POST` | `/api/airlock/push` | Allowlisted static KV paths and selected history policy |
| `POST` | `/api/migration/cutover-kv` | Zero OSS ciphertexts and exact fresh immutable `airlockRunId` |
| `POST` | `/api/migration/retire-oss` | All authorities on Enterprise and zero OSS ciphertexts |

The backend repeats every gate even if a client bypasses the frontend. Successful actions are
idempotent. Migration-precondition failures return HTTP 409 with a safe operator-facing reason.

## Verification

The full verifier is authority-aware and works before, during, and after migration:

```bash
./scripts/verify-app.sh
./scripts/verify-airlock.sh
./scripts/verify-airlock-policies.sh
```

After cutover it proves:

- Enterprise AppRole authentication inside `app-production/`;
- CRUD persisted in an Enterprise Transit envelope with no plaintext at rest or in logs;
- Enterprise database credential rotation and old-lease revocation;
- Enterprise PKI certificate hot reload;
- Enterprise Transit encrypt/decrypt proof;
- zero application errors during the verification sequence.

The backend was restarted after cutover and reloaded Enterprise PKI, Database, Transit, KV, and OSS
retirement state successfully.

## Return to OSS

To return authority to OSS for a new demonstration:

```bash
./scripts/reset-migration-demo.sh
```

This now executes the complete Enterprise-to-OSS migration: PKI and database replacement, Transit
write switching, Enterprise decrypt plus OSS encrypt for every record, reverse AirLock KV transfer,
OSS KV activation, and
local Enterprise application-client deactivation. It does not retire, stop, seal, delete, or
otherwise reduce the availability of Vault Enterprise, its keys, namespace, or infrastructure.

Do not use the script after physically sealing, deleting, or rotating away the OSS bootstrap
materials. The two trust planes must overlap while ciphertext is re-encrypted.
