# Handoff and release checklist

## Safety

- [ ] `.secrets/`, tokens, SecretIDs, database passwords, plaintext KV values, and proof payload
      material are absent from tracked files and logs.
- [ ] No action or copy implies that Vault Enterprise is retired, stopped, sealed, or deleted.
- [ ] The backend controller trust boundary and localhost-only UI boundary are documented.
- [ ] Static KV claims distinguish soft-deleted, destroyed, and recoverable versions.
- [ ] Documentation does not promise memory zeroization or cross-cluster Transit `rewrap`.

## Static validation

```bash
bash -n scripts/*.sh
npm test --prefix app/backend
make compose-config
make tf-plan-all
```

## Runtime validation

With the stack healthy (`make doctor` clean):

```bash
make verify
make rotation-test     # changes state: breaks credentials on purpose, all cases must heal
```

Validate the Enterprise target from the migration workspace before running the integration proofs.

- [ ] Forward migration completes using the exact AirLock proof `runId`.
- [ ] Reverse migration completes using a different exact proof `runId`.
- [ ] A fabricated or stale proof identifier is rejected.
- [ ] Restart recovery preserves schema-v4 migration state.
- [ ] Vault Enterprise remains initialized, unsealed, and available after return to OSS.
- [ ] `/api/status` reports zero application errors at handoff, or known errors are explained.

## Documentation

- [ ] [01_spec.md](./01_spec.md), the operator runbook, API reference, and root README match the
      implemented endpoints and scripts.
- [ ] Historical material under `input/` is clearly labeled non-canonical.
- [ ] Reusable prompts under `prompts/` repeat the security invariants.
