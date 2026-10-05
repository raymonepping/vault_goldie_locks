# Security model

## Assets

- Vault tokens, AppRole RoleIDs and SecretIDs
- Static KV values and their recoverable version history
- Transit plaintext during decrypt-and-re-encrypt
- PostgreSQL dynamic credentials and leases
- PKI private keys and issued certificate material
- Migration control state and immutable AirLock evidence

## Trust boundaries

```text
Browser (untrusted for decisions)
   |
nginx localhost UI/API proxy
   |
Backend application + migration controller
   |                         |
PostgreSQL and runtime       | authenticated private control channel
Vault clients                v
                         Hardened AirLock service
                                  |
                           ephemeral worker heap
                                  |
                         OSS and Enterprise Vaults
```

The browser initiates operator actions but never decides whether a migration stage is allowed. Every
gate is repeated in the backend. The AirLock service accepts requests only from callers possessing a
file-backed control token and has no published host port.

## Principals

| Principal | Trust | Explicit denial |
|---|---|---|
| Application AppRole | Runtime engines and config | Migration state, static subtree, proofs |
| Migration controller | Migration state and proof read | Static KV values |
| AirLock reader | Source static KV read/list | Writes, migration state, proof creation |
| AirLock writer | Destination static KV create/update | Reads, migration state, proofs |
| AirLock verifier | Destination static KV read/list | Writes and proof creation |
| AirLock attestor | Create new proof paths | Read/update proofs, migration state, static KV |

`scripts/verify-airlock-policies.sh` authenticates every relevant principal on both Vaults and checks
these capabilities using `sys/capabilities-self`.

## Proof security

AirLock writes each proof with a random UUID path, create-only ACL, and KV-v2 `cas: 0`. The same
artifact is written to both trust planes. Migration schema v4 stores only its `runId` reference.

KV cutover:

1. Requires a syntactically valid exact `airlockRunId`.
2. Reads the immutable proof from the destination Vault with the controller identity.
3. Confirms artifact `runId`, direction, and `verified=true`.
4. Re-checks every source current version through the AirLock reader.
5. Rejects missing, forged, divergent, wrong-direction, or stale evidence.

## Plaintext boundary

KV APIs necessarily return plaintext to an authorized caller. Transit cannot make the initial KV
read opaque. AirLock limits the consequence:

- one path/version at a time;
- isolated short-lived worker;
- no payload files, environment variables, CLI arguments, stdout, stderr, HTTP responses, or
  telemetry;
- no persistent volumes;
- read-only root filesystem and bounded `noexec` tmpfs;
- core dumps disabled;
- token revocation in `finally`;
- worker termination after evidence is returned.

Mutable HMAC key buffers are overwritten where practical, but Node.js may retain runtime copies.
Guaranteed memory zeroization is not claimed.

## Container controls

The AirLock service has:

- `read_only: true`;
- all capabilities dropped;
- `no-new-privileges`;
- `ulimit core = 0`;
- PID limit 64;
- `/tmp` as `noexec,nosuid,nodev` tmpfs;
- read-only credential mounts;
- no host port and no persistent volume;
- explicit init/reaping.

## Threats addressed

- Application token forges migration proof — denied by policy and immutable artifact lookup.
- Application token changes bootstrap authority — migration state is controller-only.
- AirLock writer browses destination secrets — writer has no read capability.
- Reader modifies either trust plane — reader has no write capability.
- Proof is overwritten — attestor has create without update and uses `cas: 0`.
- Source changes after proof — live freshness check blocks cutover.
- Destination history diverges — AirLock stops instead of overwriting.
- Secret appears in evidence/logs — evidence schema is value-free; worker stdio is ignored.
- Reverse migration harms Enterprise — workflows only deactivate the local application client.

## Residual risks and non-goals

- The backend contains migration-controller logic and credentials. Full backend process compromise is
  inside the controller trust boundary, although application-token compromise is not.
- Local UI actions are unauthenticated because port 8240 binds only to localhost. Do not expose it
  remotely without authentication, authorization, CSRF protection, and transport review.
- Podman machine / host root compromise defeats container isolation.
- `.secrets/` holds the lab's init files (unseal key, root tokens), Terraform state and the three
  rotators' own credentials. The application's secret-ids are not on the host: they live in
  per-role Podman volumes, written by the rotators and mounted read-only only where each role is
  used. Host filesystem protection is still required.
- AppRole user lockout is shortened to 5 attempts / 30s (all nodes): long enough to stop guessing a
  CIDR-bound UUID, short enough never to outlast a rotator repair.
- AirLock skips soft-deleted versions and cannot recover destroyed versions.
- Transit keys and PKI private keys are not exported or migrated.
- This laboratory is not a production HA, DR, compliance, or performance benchmark.
