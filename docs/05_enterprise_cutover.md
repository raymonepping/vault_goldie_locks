# Phase 3: OSS to Enterprise cutover

Use <http://127.0.0.1:8240/#migration> to move one authority at a time. The controls are unlocked
only when their prerequisites pass.

## Sequence

1. Validate the Enterprise namespace and its scoped identities.
2. Move PKI issuance and hot-reload the Enterprise certificate.
3. Move the database pool and revoke the prior OSS lease.
4. Switch new Transit writes to Enterprise while preserving dual reads.
5. Re-encrypt protected records in bounded batches until no OSS envelopes remain.
6. Run AirLock in `current` or `all` history mode for the allowlisted static KV subtree.
7. Inspect the value-free receipt and version mappings, explicitly select the exact immutable
   AirLock `runId`, and move KV authority.
8. Deactivate the OSS application client only after all proofs are green.

AirLock copies recoverable KV-v2 values and preserves authoritative source-to-destination version
mapping. Deleted versions are represented without secret data; destroyed versions are reported and
cannot be reconstructed. See [07_vault_airlock.md](./07_vault_airlock.md).

## Cutover gates

- The target AppRole is authenticated in `app-production/`.
- The replacement TLS context and database pool validate before activation.
- The legacy ciphertext count is zero before KV activation.
- The supplied `runId` resolves to a fresh, successful, direction-matching proof in the destination
  Vault; a client-supplied summary or invented identifier is insufficient.
- The frontend does not auto-select the latest proof. Its transfer chamber requires an explicit
  operator selection before enabling the KV action; the backend independently revalidates it.
- Portable schema-v4 state is mirrored to both Vaults after every transition.

The final action retires only the application's OSS route. Vault OSS itself remains available for
the reverse demonstration.

The forward path is deliberately operator-driven in the migration workspace. Inspect
`/api/status` and the activity timeline after each gate; never infer completion solely from an HTTP
2xx response to an earlier step.
