# vault_goldie_locks — Changing the Locks

A CRUD app that moves its trust between Vault OSS and Vault Enterprise
(`app-production/`) and back. Both Vaults, the seal server, PostgreSQL and the
app run here on Podman + Make + Terraform; nothing depends on vault_reference.

## Rules

- Operate through `make` (`make help`). Compose only via
  `scripts/compose.sh <stack> …`; Terraform only via `scripts/tf.sh <root> …`.
- Check with `make verify` (and `make doctor`) before and after a change;
  `make tf-plan-all` must stay clean.
- No tokens, secret-ids, passwords or the licence in tracked files, compose
  files or environment variables. Secrets live in `.secrets/`. The only
  credentials handed over are the three rotators' (`make rotator-bootstrap`);
  never issue an application secret-id or a seal token by hand.
- After touching identity, run `make rotation-test` (it breaks credentials on
  purpose; all five cases must heal).
- The backend and AirLock must keep reading AppRole credentials from disk at
  every login; a rotation must never need a restart.
- No `-tls-skip-verify`, `VAULT_SKIP_VERIFY` or `NODE_TLS_REJECT_UNAUTHORIZED=0`.
- Filter every `podman` command by `gold-`. Never touch `vref-*`, `srot-*`,
  `demo-*` or other projects' containers. Never prune volumes; `make
  clean-slate` is the only path that removes them.
- Enterprise is never retired: no workflow may stop, seal or modify vault-ent,
  its namespace, engines or data beyond this app's own client.
- Scripts are bash. Do not pipe into `grep -q` under `pipefail`.
- UI changes follow `DESIGN.md`; colour only for state. Keep every id and
  state class `app.js` uses.
- Do not commit, tag or push unless asked. `commit_gh` stages everything.

## Where things are

- Design system: `DESIGN.md`. Stacks and persistence: `compose/README.md`.
- Build log and lessons: `docs/STATE.md`. Prompts: `prompts/podman/`.
- Runbook: `docs/09_operator_runbook.md`.
