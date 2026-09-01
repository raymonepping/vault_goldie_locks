# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
