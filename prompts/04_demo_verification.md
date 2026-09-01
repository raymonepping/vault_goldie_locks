# Demo verification prompt

```text
Prepare a fresh, evidence-backed Changing the Locks demonstration.

1. Start/recover Vault OSS and provision the Enterprise namespace using docs/09_operator_runbook.md.
2. Run the OSS, policy, AirLock, and application verifiers without printing secret files.
3. Capture GET /api/status as the baseline.
4. Perform the forward UI sequence one gate at a time, choosing an AirLock history mode and binding
   KV cutover to the exact returned runId.
5. Prove Enterprise authority for PKI, database, Transit, KV, and stored-record envelopes.
6. Run scripts/reset-migration-demo.sh to return to OSS through the real reverse path.
7. Prove OSS authority, zero Enterprise envelopes, a deactivated Enterprise application client, and
   a still healthy and available Enterprise cluster/namespace.
8. Restart backend/frontend and repeat application verification to prove state recovery.

Report actual counters and failures. Do not claim zero downtime from a point-in-time verifier, and
do not claim unimplemented Enterprise features.
```
