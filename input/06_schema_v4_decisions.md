# Adopted schema-v4 and AirLock decisions

This record resolves the proposals in [04.md](./04.md) and [05.md](./05.md). The canonical detail is
in [docs/07_vault_airlock.md](../docs/07_vault_airlock.md).

## Adopted

- Static KV migration is a distinct lock; copying only application configuration is insufficient.
- Operators choose `current` or `all` recoverable KV-v2 versions.
- Version mapping is explicit because replayed destination version numbers need not equal source
  version numbers.
- A fresh random `runId` identifies each transfer.
- Proofs are immutable destination Vault documents written through a create-only attestor with
  CAS 0. Portable state stores only the selected `airlock_run_id`.
- KV cutover requires the exact run ID and re-reads the proof from the destination Vault. Direction,
  destination, schema, freshness, verification status, and inventory digest must match.
- Runtime application principals are denied migration state, static KV, and proofs.
- AirLock reader, writer, verifier, attestor, and migration-controller identities are separate.
- AirLock has no host port and runs read-only with dropped capabilities, no-new-privileges, a PID
  limit, disabled core dumps, and a noexec/nosuid/nodev temporary filesystem.
- Soft-deleted versions are represented as deletions; destroyed versions are non-recoverable and
  reported rather than fabricated.
- Forward and reverse migration use the same controls. Vault Enterprise always remains available.

## Claims deliberately not made

- JavaScript or garbage collection cannot guarantee immediate heap zeroization.
- Independent Transit keys cannot be moved with cross-cluster `rewrap`; records require decrypt and
  re-encrypt inside a controlled process boundary.
- A compromised backend controller process is not outside the controller trust boundary. Separation
  protects against a stolen application token, not full backend process compromise.
- The demo does not provide production authentication for the localhost operator UI.
