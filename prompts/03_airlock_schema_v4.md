# AirLock and schema-v4 review prompt

```text
Audit or change Vault AirLock as a hostile-boundary component.

Trace authorization independently for OSS and app-production/: runtime application, migration
controller, reader, writer, verifier, and create-only proof attestor. Confirm deny behavior with
real AppRole logins. The allowlist is secret/changing-locks/static/** only.

For each run, verify:
- a cryptographically random runId and explicit to-enterprise/to-oss direction;
- current or all recoverable KV-v2 history behavior;
- authoritative source-to-destination version mapping;
- safe handling of soft-deleted and destroyed versions;
- value-free inventories and digests;
- destination read-back verification;
- an immutable destination proof created with CAS 0;
- portable schema-v4 state containing only airlock_run_id, never a trusted proof summary;
- rejection of missing, fabricated, stale, wrong-direction, wrong-destination, or failed proofs;
- no plaintext, values, HMACs, credentials, or ciphertext payloads in logs or public responses.

Review container hardening and confirm AirLock has no host port. Be explicit that JavaScript does not
guarantee memory zeroization and that the backend controller remains a separate residual boundary.
Run npm tests, scripts/verify-airlock-policies.sh, and scripts/verify-airlock.sh.
```
