# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased] — Podman, Make, Terraform; self-contained Enterprise

### Changed

- Runs on Podman: one compose project per stack (`seal`, `oss`, `ent`, `data`, `app`) on network
  `gold-internal`, every operation behind `make` (`make help`). `docker-compose.yml` is gone.
- **Vault Enterprise is part of this repository** (`vault-ent`, 2.0.4-ent, namespace
  `app-production/`). Nothing depends on vault_reference anymore; its licence is imported once into
  `.secrets/vault/license.hclic` (`make license`) and mounted as a file.
- Vault OSS moved from file storage, HTTP and a Shamir key held by an unseal sidecar to Raft, TLS
  1.3 and Transit auto-unseal through a new seal node, `vault-s`. Each cluster has its own key,
  token and seal agent.
- Provisioning is Terraform (`terraform/vault-{seal,oss,ent}`, module `goldie-target` applied to
  both targets) plus a create-only KV seed; the two imperative provisioning scripts are gone.
- PostgreSQL 17.11; each Vault connects as its own non-superuser management role, root-rotated so
  only Vault knows the password.
- Machine identities: per-cluster rotators keep all twelve application secret-ids valid on Vault's
  answer (one volume per role, mounted only where used); a seal rotator and two Vault Agents keep
  the seal tokens fresh. The only hand-over is the rotators' own credential.
- UI: Daylight Glass design system (`DESIGN.md`), self-hosted fonts, same-origin CSP; every
  behaviour, endpoint and id unchanged.

### Added

- `make trust`, `make untrust`, `make trust-status`: trust the lab CA in the macOS System keychain
  so both Vault UIs (8220, 8230) load without a warning (pattern from vault_reference).
- `make bootstrap`, `up`, `down`, `verify` (sections vault, database, identity, app), `doctor`,
  `rotation-test` (five self-healing cases), `agents-status`, `agents-recover`, `rotate-now`,
  `seal-token-status`, `backup`, `clean-slate`, `tf-plan-all`, `db-rotate-root`.

### Fixed

- Container names have one dash, after the prefix: `gold-vault_s`, `gold-vault_oss`, `gold-vault_ent`,
  `gold-seal_rotator`, `gold-seal_agent_oss`, `gold-seal_agent_ent`, `gold-oss_rotator`,
  `gold-ent_rotator`, `gold-seal_volume_init`, `gold-app_volume_init` (Podman tools showed only the
  part after the last dash). Hostnames keep their dashes. Scripts derive every name in one helper,
  `gold_container` in `scripts/names.sh`. Switch over with `make down && make up`.

- The backend exited when Vault revoked a lease whose idle pool connection it terminated (no
  `'error'` listener on the `pg` pool).
- AppRole user lockout (Vault default 15 minutes) could outlast a secret-id repair by far; bounded
  to 5 attempts / 30s on every node.
- Revocation statements could not end a revoked role's sessions as a non-superuser
  (`createrole_self_grant = 'inherit'` on the management roles).

## [1.0.0] — Initial release

### Added

**Vault OSS baseline**
- Vault OSS on conflict-free host port `8220` with file storage and audit logging.
- KV v2 at `secret/`, provisioned with application config and the allowlisted static subtree.
- Non-exportable Transit key `customer-data`.
- PKI issuer and `backend-app` role for `backend.local`.
- PostgreSQL dynamic role `backend-app` with short-lived credentials.
- Application AppRole restricted to runtime engines.
- Migration-controller AppRole for portable state and immutable proof reads.
- Separate AirLock reader, writer, verifier, and create-only proof-attestor AppRoles.

**Connected application**
- Node.js HTTPS backend with AppRole authentication, dynamically credentialed PostgreSQL pool,
  reloadable TLS context, and envelope-routed Transit reads.
- nginx frontend serving the operator UI and proxying `/api`.
- PostgreSQL storing item metadata and ciphertext; plaintext never persisted.
- CRUD endpoints with Transit-encrypted values and per-record envelope routing.
- In-process database pool rotation: validate, atomic swap, drain, revoke old lease.
- In-process PKI reload without process restart.
- Schema v4 migration state mirrored to both Vault namespaces; newest-timestamp bootstrap.

**Vault Enterprise landing zone**
- `app-production/` namespace on the Vault Reference cluster with isolated KV v2, Transit, PKI,
  Database, AppRole, and four AirLock roles.
- Idempotent `provision-enterprise-target.sh` script.

**Forward migration (OSS → Enterprise)**
- Gated `/api/migration/*` endpoints with server-enforced prerequisites.
- PKI cutover with in-process TLS hot-reload.
- Database cutover with pool validation, atomic swap, and old-lease revocation.
- Transit new-write switch with envelope-routed dual reads preserved.
- Bounded batch record re-encryption (decrypt OSS, encrypt Enterprise, in-memory only).
- AirLock `current` and `all recoverable versions` transfer modes.
- KV authority cutover bound to an exact, fresh, immutable `runId` from the destination Vault.
- OSS application client deactivation (Vault OSS remains running for reverse demonstration).

**Reverse migration (Enterprise → OSS)**
- Full bidirectional symmetric path through `/#migration` and `reset-migration-demo.sh`.
- Enterprise envelopes re-encrypted through OSS; Enterprise application client deactivated.
- Vault Enterprise never sealed, stopped, or modified by return path.

**Vault AirLock**
- Private hardened service with read-only root filesystem, dropped capabilities,
  `no-new-privileges`, disabled core dumps, PID limit, and no host port.
- Per-run ephemeral worker with reader/writer/verifier/create-only-attestor identity separation.
- Explicit `current` and `all` version policies with source-to-destination version mapping.
- Safe handling of soft-deleted versions (represented without values) and destroyed versions
  (reported as irrecoverable, not fabricated).
- Immutable KV-v2 proof artifacts (`cas: 0`) written to both Vaults per run.
- Value-free evidence: paths, version counts, Boolean outcomes, Vault audit request IDs only.
- AirLock freshness check at KV cutover; stale or fabricated `runId` is rejected.

**Operator frontend**
- Five workspaces: Overview, Three Locks, Protected Records, Activity, Migration.
- Live authority and namespace from `/api/status`; all migration prerequisites visible.
- AirLock transfer chamber with value-free inventory, identity pipeline, version mapping,
  explicit `runId` selection, and immutable proof display.

**Verification scripts**
- `verify-vault-oss.sh` — trust primitives and principal capabilities.
- `verify-airlock-policies.sh` — AirLock identity separation on both Vaults.
- `verify-airlock.sh` — transfer integrity, version mapping, and immutable proof.
- `verify-app.sh` — CRUD, Transit routing, pool rotation with revocation, TLS reload.

**Documentation**
- Full canonical documentation suite: specification, phase guides (OSS baseline, connected
  application, Enterprise landing zone, forward cutover, bidirectional portability), AirLock
  design, security model, operator runbook, API reference, and release checklist.
- Input register of historical research and adopted decision records.
- Reusable prompt library covering implementation guardrails, backend/frontend changes, AirLock
  review, and demo verification.

## [Unreleased]

### Added
### Changed
### Deprecated
### Removed
### Fixed
### Security
