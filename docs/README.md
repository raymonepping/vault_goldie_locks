# Documentation index

The documents in this directory describe the fully implemented project. Files in `../input` are
research and design provenance; files in `../prompts` are reusable maintenance contracts. When they
disagree with this directory, the implementation-backed specification and current source code win.

## Recommended reading order

1. [01_spec.md](./01_spec.md) — canonical scope, architecture, invariants, and acceptance criteria.
2. [02_phase1_oss_baseline.md](./02_phase1_oss_baseline.md) — Vault OSS provisioning and paths.
3. [03_phase1_application.md](./03_phase1_application.md) — backend, frontend, persistence, and TLS.
4. [04_enterprise_migration.md](./04_enterprise_migration.md) — Enterprise namespace landing zone.
5. [05_enterprise_cutover.md](./05_enterprise_cutover.md) — forward OSS → Enterprise workflow.
6. [06_bidirectional_portability.md](./06_bidirectional_portability.md) — reverse Enterprise → OSS workflow.
7. [07_vault_airlock.md](./07_vault_airlock.md) — versioned static KV migration and immutable proof.
8. [08_security_model.md](./08_security_model.md) — trust boundaries, principals, threats, and non-goals.
9. [09_operator_runbook.md](./09_operator_runbook.md) — startup, migration, verification, and recovery.
10. [10_api_reference.md](./10_api_reference.md) — backend API and migration gates.
11. [release-checklist.md](./release-checklist.md) — pre-handoff and release checks.
12. [STATE.md](./STATE.md) — the Podman + Make + Terraform migration (2026-10-05): what each
    `prompts/podman/` step did, and what it found.

The UI's design system is [../DESIGN.md](../DESIGN.md); stacks and persistence are in
[../compose/README.md](../compose/README.md).

## Truth and status conventions

- Avoid hard-coding "current authority" in narrative documents. Query `GET /api/status`.
- `retired OSS` means the Goldie Locks OSS application client is locally disabled; Vault OSS
  remains available for the reverse demonstration.
- `deactivated Enterprise client` never means Vault Enterprise is retired. Enterprise must remain
  initialized, unsealed, and available.
- "Memory-only" does not mean zero-plaintext computation or guaranteed garbage-collected-memory
  zeroization.
- An AirLock proof is authoritative only when read from
  `secret/changing-locks/airlock-proof/<runId>`, not when copied into UI or request data.

## Source directories

| Directory | Purpose |
|---|---|
| `docs/` | Canonical implemented behavior and operating instructions |
| `input/` | Historical discussions, decisions, and external reviews |
| `prompts/` | Reusable prompts constrained to the current architecture |
