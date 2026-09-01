# Phase 4: Enterprise to OSS return

The reverse path proves application portability without exporting Transit keys and without harming
Vault Enterprise. It replaces each Enterprise-backed application authority with fresh OSS trust.

## Sequence

1. Reactivate and authenticate the retained OSS target.
2. Issue through OSS PKI and reload the overlapping trust context.
3. Validate and activate a fresh OSS database pool, then revoke the Enterprise lease.
4. Switch new Transit writes to OSS while retaining Enterprise reads.
5. Decrypt Enterprise envelopes and re-encrypt them through OSS in bounded, memory-only batches.
6. Run AirLock from Enterprise to OSS in `current` or `all` history mode.
7. Review the reverse receipt and version mappings, explicitly select that exact destination proof
   `runId`, and restore OSS KV authority.
8. Deactivate only the Goldie Locks Enterprise application client.

Run the idempotent scripted return workflow with:

```bash
./scripts/reset-migration-demo.sh
```

## What portability means here

Transit keys remain non-exportable. A record therefore moves by decrypting with the source Vault
and encrypting with the destination Vault while plaintext exists briefly in process memory. Static
KV follows the same controlled-boundary principle through AirLock. Engines, policies, roles, and
issuers are recreated rather than copied as opaque storage.

## Enterprise remains available

The reverse workflow never seals or stops Enterprise nodes, removes `app-production/`, disables
engines or auth mounts, deletes data, or revokes administrative identities. Its final action clears
only this application's Enterprise runtime client. Revalidation can reconnect it for another
forward run.

The current authority is mutable operational state. Confirm it in the UI or `GET /api/status`
rather than treating this document as a live-state assertion.
