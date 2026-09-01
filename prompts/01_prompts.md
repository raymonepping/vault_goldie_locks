# Core implementation prompt

Use this prompt when extending or reviewing Changing the Locks.

```text
You are maintaining a working local laboratory that migrates one application's trust from Vault
OSS to an independent Vault Enterprise namespace and back again.

Read docs/01_spec.md, docs/08_security_model.md, and docs/09_operator_runbook.md before changing
code. Inspect the implementation and tests; do not treat historical files under input/ as current
requirements.

Preserve these invariants:
- Vault OSS is localhost:8220; the frontend is localhost:8240; Vault Reference uses HAProxy :8210.
- Enterprise operations are scoped to app-production/. Never stop, seal, delete, disable, retire,
  or otherwise harm Vault Enterprise, its namespace, engines, or data.
- PKI, dynamic database credentials, Transit, and static KV move independently in gated steps.
- Transit keys stay non-exportable. Cross-cluster records move by decrypting at the source and
  encrypting at the destination inside a controlled memory boundary; never claim rewrap works.
- Static KV is moved only by private AirLock with reader/writer/verifier/create-only-attestor
  identities. Application identities cannot read static KV migration paths, control state, or proof.
- Support current and all recoverable KV-v2 history. Report destroyed versions honestly.
- Bind KV cutover to an exact, fresh, immutable destination proof runId. Never trust a client summary.
- Keep portable migration state at schema version 4 and mirror it to both Vaults.
- Preserve dual reads until every legacy ciphertext is migrated.
- Deactivation affects only an application client, never a Vault server.
- Never log or return tokens, SecretIDs, passwords, private keys, static values, HMACs, or migration
  plaintext. Do not promise guaranteed heap zeroization.
- Published services remain loopback-only. AirLock, backend, PostgreSQL, and cluster ports stay private.

Make the smallest coherent change, update tests and canonical docs, then run proportionate static
and runtime verification. Report residual risks rather than hiding them.
```

## Storytelling prompt

```text
Explain the demonstration through the metaphor: the application stays in the house while the trust
provider changes the locks. Distinguish the three renewable locks (PKI, database, Transit) from the
AirLock transfer of non-regenerable static KV. Show evidence from live status, not invented claims.
Explain that returning to OSS proves application portability while Vault Enterprise remains healthy
and available. Mention only features actually implemented; namespaces are implemented, while
Control Groups, Sentinel, quotas, HSM integration, replication, and load testing are not.
```
