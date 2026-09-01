# Phase 4: bidirectional portability and OSS return

## Outcome

Goldie Locks has completed a genuine Vault Enterprise-to-OSS reverse migration. This is not a
configuration reset: each trust primitive was replaced and every Enterprise Transit ciphertext was
decrypted through Enterprise and re-encrypted through OSS in memory.

Current live state:

| Primitive | Authority | Proof |
|---|---|---|
| Application configuration | OSS KV | `environment=oss-baseline`, `active_vault=oss` |
| Backend TLS | OSS PKI | Issuer is `Changing the Locks OSS Root CA` |
| PostgreSQL pool | OSS Database Secrets | Active identity is `v-oss-backend-…`; Enterprise lease was revoked |
| New encryption | OSS Transit | Envelope is `vault-transit://vault-oss/root/customer-data/...` |
| Stored ciphertext | OSS Transit | Enterprise envelope count is zero |
| Vault Enterprise | Available and unchanged | Cluster, namespace, engines, and data remain online |
| Goldie Locks Enterprise client | Inactive | Only the namespace-scoped client is disabled after restart |

The Vault Enterprise server and namespace remain online and intact for the next forward
demonstration. The running application simply does not use Enterprise for KV, PKI, database
credentials, encryption, or decryption while its client is inactive.

## Non-negotiable Enterprise availability invariant

Reverse migration never retires Vault Enterprise. The application and automation do not:

- seal or stop Enterprise Vault nodes;
- delete or disable `app-production/`;
- disable Enterprise secrets engines or authentication mounts;
- revoke cluster administration identities;
- remove Enterprise data, keys, issuers, or database roles.

The final reverse action only clears Goldie Locks' in-memory Enterprise token and marks that local
client inactive. Vault Enterprise remains healthy and immediately reusable by re-authenticating the
same namespace-scoped application client.

## Why this is a no-lock-in proof

Vault Transit keys are intentionally non-exportable. Portability therefore does not mean copying an
Enterprise key into OSS. The reverse worker performs:

```text
PostgreSQL Enterprise envelope
  -> Enterprise Transit decrypt
  -> plaintext held only in process memory
  -> OSS Transit encrypt
  -> atomic PostgreSQL envelope replacement
```

After the Enterprise count reaches zero, Enterprise access can be closed without making any record
unreadable. PKI and dynamic database identities are similarly replaced rather than transferred.

## Portable control state

Migration state is mirrored to both locations while both clients are active:

```text
Vault OSS:        secret/changing-locks/migration
Vault Enterprise: app-production/secret/changing-locks/migration
```

Each state document includes an ISO timestamp. On startup the backend reads both available copies
and selects the newest. It then bootstraps PKI, database, Transit, and KV from the recorded authority
before disabling the retired client. Consequently, moving back to OSS does not leave a hidden
runtime dependency on Enterprise KV.

## Frontend workflow

Open <http://127.0.0.1:8240/#migration>. The **Enterprise → OSS** portability section contains real,
backend-gated controls:

1. Reactivate and validate OSS.
2. Replace Enterprise PKI with OSS PKI using overlapping trust.
3. Validate and atomically swap to an OSS-issued database pool, then revoke Enterprise credentials.
4. Switch all new Transit writes to OSS.
5. Reverse-migrate Enterprise ciphertext batches until the counter reaches zero.
6. Return current or all recoverable static KV versions through AirLock and verify them in OSS.
7. Restore OSS KV configuration authority after the AirLock proof passes.
8. Deactivate only the Goldie Locks Enterprise client; Vault Enterprise remains available.

The reverse section is now complete. The forward **OSS → Enterprise** section is reset and ready for
the operator to perform manually. Its first Enterprise action automatically reactivates the retained
namespace-scoped client.

## Automated reverse orchestration

The same sequence can be performed idempotently from the command line:

```bash
./scripts/reset-migration-demo.sh
```

Despite its historical filename, this script no longer resets flags. It calls each reverse API,
walks every Enterprise ciphertext batch, and refuses final client deactivation until all backend
gates pass.

## Verification

The authority-aware verifier passes with only the Enterprise application client inactive:

```bash
./scripts/verify-app.sh
```

It proves OSS Transit persistence, CRUD, dynamic database rotation and revocation, PKI live reload,
zero plaintext persistence/logging, and zero application errors. The backend was restarted before
verification to prove the OSS state is independently recoverable.

AirLock has its own value-free verifier:

```bash
./scripts/verify-airlock.sh
./scripts/verify-airlock-policies.sh
```
