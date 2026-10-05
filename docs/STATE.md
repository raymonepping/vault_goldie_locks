# Migration state

What each prompt in `prompts/podman/` did, what it deferred, and what was
learned on the way. Newest last.

## 01.01 — Foundation (2026-10-05)

Done:

- Branch `podman-make-terraform` (carries the uncommitted multi-target
  Dockerfile, image names and `scripts/application-images.sh` from `main`).
- Layout: `compose/<stack>/` (seal, oss, ent, data, app, common),
  `config/defaults.env`, `vault/`, `vault-tls/`, `terraform/`,
  `postgres/init/`.
- `Makefile` (every section up front; later prompts add the scripts).
- Wrappers from secret_rotation, renamed: `common.sh`, `compose.sh`,
  `podman-check.sh`, `network.sh`, `ports-check.sh`, `env-init.sh`,
  `gen-certs.sh`, `clock-sync.sh`. New: `license.sh`.
- Licence imported once from `../vault_reference/.env` into
  `.secrets/vault/license.hclic`. The old `.env` held the same licence (hash
  compared, never printed).
- Moved to `.secrets/legacy/2026-10-05/docker-era/`: the 24 files of the last
  Docker run (OSS init + unseal key, the 12 AppRole JSON files, both rotator
  credentials, CA PEMs, postgres admin password, airlock control token) and the
  old `.env` (as `dot-env`).

Notes:

- The `vault-ent-*.json` files in legacy are secret-ids for Goldie's roles in
  **vault_reference's** `app-production/` namespace. They were 24h secret-ids
  issued 2026-09-03 and have expired. That namespace still holds Goldie's old
  configuration; this project no longer touches vault_reference, so cleaning
  it up is a decision for whoever runs vault_reference.
- `.gitignore` ignores `*.env`, `*.pem`, `*.crt`, `/prompts/*`: added
  `!config/defaults.env`. `vault-tls/` and `prompts/podman/` stay untracked
  under the existing rules (`make gen-certs` regenerates `vault-tls/`).
- The shell's `ls` is an alias that decorates output: `ls | grep` patterns do
  not match. Scripts use `find`.

## 02.01 — vault-s, vault-oss, vault-ent (2026-10-05)

Done:

- `vault/vault-s/config.hcl` (Shamir), `vault/vault-{oss,ent}/config.hcl`
  (Transit seal through vault-s, keys `autounseal-oss` / `autounseal-ent`;
  vault-ent with `license_path`), policies `vault/policies/autounseal-*.hcl`.
- `compose/seal` (vault-s; rotator and agents defined for 05.01),
  `compose/oss`, `compose/ent`; hardened, volumes labelled `io.gold.data=true`.
- `vault-bootstrap.sh` (four-case init table per cluster, one key, policy and
  fallback token per node), `vault-unseal.sh`, `vault-status.sh`,
  `vault-wait.sh`, `vault-up.sh`, `vault-recreate.sh`, `vault-login.sh`,
  `seal-up.sh`, `verify.sh` section `vault`.

Validated: bootstrap from empty volumes; second run changes nothing; `make
vault-down && make vault-up`; `make verify` vault section 20/20 (vault-oss is
Community, vault-ent Enterprise with an autoloaded licence).

## 03.01 — PostgreSQL and Terraform (2026-10-05)

Done:

- `compose/data` (postgres 17.11-alpine, no host port), passwords in
  `.secrets/postgres/` mounted as files. `postgres/init/01-schema.sql`
  (`REVOKE CONNECT … FROM PUBLIC`), `02-roles.sh`: `vault_oss_mgmt`,
  `vault_ent_mgmt` (CREATEROLE, grant options, not superuser).
- `terraform/modules/goldie-target` (KV v2, Transit + `customer-data`, PKI root +
  role, database connection + `backend-app` role, the six policies verbatim,
  six AppRoles bound to the `gold-internal` subnet, `goldie-rotator`).
  Roots `vault-oss`, `vault-ent` (namespace + aliased provider, `v-ent-…`
  username template), `vault-seal`.
- `tf.sh`, `vault-seed.sh` (create-only), `trust-bundle.sh`,
  `db-rotate-root.sh`; `verify.sh` section `database`.

Validated: tf-all from empty; tf-plan-all clean before and after root
rotation; seed twice (second run writes nothing); each Vault issues a working
credential, revokes it while it still has an open session, the role is
dropped; both initial management passwords refused after root rotation.

Learned:

- PostgreSQL 16+ makes a CREATEROLE user ADMIN of the roles it creates but
  not INHERIT, so `pg_terminate_backend()` in a revocation statement fails
  with "permission denied" whenever the revoked user still has a session.
  `ALTER ROLE … SET createrole_self_grant = 'inherit'` on the management
  users fixes it narrowly. secret_rotation has the same latent bug (its
  revocation test never holds a session open).
- The old "credential-rotator" role rotated its own 24h secret-id: down for a
  day, dead for good. Replaced by `goldie-rotator` (`secret_id_ttl = 0`,
  CIDR-bound), delivered by `make rotator-bootstrap`.

## 04.01 — App runtime (2026-10-05)

Done:

- `compose/app`: `gold-oss-rotator`, `gold-ent-rotator` (uid 1000, one volume
  per role), `gold-airlock` (only its eight roles), `gold-backend` (only
  backend-app + migration-controller of both clusters), `gold-frontend`
  (unprivileged nginx, read-only root, lazy upstream, CSP). No host port except
  8240.
- Backend: `VaultClient` reads role-id/secret-id from a directory at every
  login (JSON still accepted; `npm test` 5/5). `Containerfile`s,
  `.containerignore`s; `app-build.sh`, `application-images.sh` on Podman
  (push keeps the Docker Hub / GHCR flow; `localhost/` refused for push).
- Verify scripts on Podman; `verify-airlock-policies.sh` logs in inside the
  rotator containers. `verify.sh` sections `identity`, `app`.
- Removed `docker-compose.yml` (copy with the uncommitted image edits in
  `.secrets/legacy/2026-10-05/docker-era/`), `config/vault-oss/`,
  `config/postgres/`, the five replaced scripts.

Notes:

- `verify-airlock.sh` checks an *idempotent re-run*. On a fresh stack the
  Enterprise side is empty, so `verify` does the first OSS → Enterprise
  transfer itself (data and proof only; no authority moves).

## 05.01 — Seal plane identity (2026-10-05)

Done:

- `gold-seal-rotator` (seal-oss, seal-ent; 90-day secret-ids), one Vault
  Agent per node with its own sink volume, `seal-token-status.sh`,
  `agents-status.sh`, `agents-recover.sh`, `rotate-now.sh`, `doctor.sh`,
  `test-rotation.sh`, `bootstrap.sh`, `backup.sh`, `clean-slate.sh`.
- Both nodes run on their agent's token (`make vault-recreate NODE=…`).

Validated: `make rotation-test` 23/23 (all five cases);
`make down && make up && make verify` 72/72.

Learned (both found by the first run of `make rotation-test`):

- **The backend crashed when a lease was revoked.** Its `pg` pools had no
  `'error'` listener; when Vault's revocation ended an idle session, Node
  exited on the unhandled event. Fixed in `app/backend/src/database.js` (log
  and let the pool drop the client; the next query rotates to a fresh
  credential, which the code already did).
- **AppRole user lockout turned a 60s gap into a 15-minute outage.** The
  restarted backend retried the destroyed secret-id 5 times; Vault locked the
  role-id for its default 15 minutes, long after the rotator had re-issued,
  and a locked-out login answers a bare "permission denied". All three nodes
  now set `user_lockout "approle"` to 5 attempts / 30s. `vault read
  sys/locked-users` shows it.

## 06.01 — Design system (2026-10-05)

Done:

- `DESIGN.md` at the root: Daylight Glass (vault_reference → secret_rotation),
  with this app's own state map (authority = which Vault holds a lock, cipher
  = ciphertext / keys / run ids, ok = complete / ready / verified, warn = a
  gate waiting on the operator, denied = unavailable / destructive).
- `app/frontend`: new shell (rail with groups and legend, sticky bar with the
  status line and the active trust plane, footer in flow), `styles.css`
  rewritten on `--vr-*` tokens, fonts self-hosted in `app/frontend/fonts/`,
  `shell.js` for the narrow-screen sheet, CSP `default-src 'self'`.
  `app.js` unchanged: every id, the `.site-nav` routing links, `body[data-view]`
  and the state classes it toggles are kept.
- Screenshots in `docs/screenshots/` (1440 wide and 390 wide), zero console
  errors.

Learned:

- Headless Chrome has a minimum window width (~500px): `--window-size=390,…`
  crops a wider viewport and looks like horizontal overflow. Measure with a
  real 390px viewport (Playwright, `channel: "chrome"`): scrollWidth = 390.
- Flex children default to `min-width: auto`; a nowrap value in the bar can
  widen the whole shell. `.shell > * { min-width: 0 }`.

## 07.01 — Resilience and docs (2026-10-05)

Done:

- `doctor.sh`, `backup.sh` (three snapshots, pg_dump + globals, secrets tar),
  `clean-slate.sh`, `bootstrap.sh`.
- Docs: README (architecture, quick start, machine identities, images, layout),
  `compose/README.md`, `CLAUDE.md`, CHANGELOG, `docs/01` (scope, endpoints),
  `02`, `04`, `08`, `09` (rewritten for make), `10`, `release-checklist.md`,
  `docs/README.md`.

Final validation (2026-10-05), from zero: `CONFIRM=DELETE make clean-slate &&
make bootstrap` → verify 73/73; `make rotation-test` 23/23; `make down && make
up && make verify` 72/72; `make doctor` clean; `make tf-plan-all` no changes
on all three roots.
