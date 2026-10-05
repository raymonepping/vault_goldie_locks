# Compose stacks

One Compose project per stack, named `gold-<stack>`, all on the external
network `gold-internal`. Run them through `make` (or
`scripts/compose.sh <stack> …`), never with a bare `podman compose`: the
wrapper sets the project name, project directory and both env files
(`config/defaults.env`, then `.env`).

| Stack | Contains | Needs first |
| --- | --- | --- |
| `seal` | `gold-vault-s`: single-node Raft, Shamir 1-of-1, Transit keys `autounseal-oss` and `autounseal-ent`. Never unseals itself; `make unseal` does. `gold-seal-rotator` keeps the secret-ids of `seal-oss` and `seal-ent` valid; `gold-seal-agent-oss` / `-ent` keep each node's Transit seal token fresh in its own sink volume. | network, TLS; rotator and agents need `make tf-seal` and `make rotator-bootstrap` |
| `oss` | `gold-vault-oss`: Vault Community, auto-unseals through vault-s. | vault-s unsealed |
| `ent` | `gold-vault-ent`: Vault Enterprise (licence file), auto-unseals through vault-s; the app lives in namespace `app-production/`. | vault-s unsealed, `make license` |
| `data` | `gold-postgres`: PostgreSQL 17, database `changing_locks`, management roles `vault_oss_mgmt` and `vault_ent_mgmt`. No host port. | network |
| `app` | `gold-oss-rotator`, `gold-ent-rotator` (six AppRole secret-ids each), `gold-airlock`, `gold-backend`, `gold-frontend` (:8240). | both Vaults configured by Terraform, postgres, trust bundle |

## Persistence

| Service | Volume / mount | Class | In `make backup` |
| --- | --- | --- | --- |
| vault-s | `gold-seal_vault-s-data` | persistent | yes (Raft snapshot: holds both Transit keys, without which neither cluster unseals) |
| vault-oss, vault-ent | `gold-oss_vault-oss-data`, `gold-ent_vault-ent-data` | persistent | yes (Raft snapshots) |
| all three nodes | `gold-*_vault-*-audit` | persistent | no |
| postgres | `gold-data_postgres-data` | persistent | yes (`pg_dump` + globals) |
| all nodes | `vault/*/config.hcl`, `vault-tls/` | host | tracked / regenerated |
| vault-ent | `.secrets/vault/license.hclic` | host | yes |
| vault-oss, vault-ent | `.secrets/vault/transit-token-{oss,ent}` (bootstrap fallback seal tokens) | host | yes |
| seal agents, nodes | `gold-seal_seal-token-{oss,ent}` (the Transit token each node starts with) | ephemeral content | no |
| seal rotator, seal agents | `gold-seal_approle-seal-{oss,ent}` | persistent | no (re-issued on an empty volume) |
| rotators | `.secrets/vault/rotator-{seal,oss,ent}/` (their own AppRole) | host | yes |
| rotators, backend, AirLock | `gold-app_approle-{oss,ent}-<role>` (12 volumes: role-id, secret-id, metadata) | persistent | no (re-issued on an empty volume) |
| backend, AirLock | `.secrets/app/airlock-control-token` (AirLock's control channel) | host | yes |
| frontend | `.secrets/vault/trust-bundle.pem` (both PKI roots) | host | yes |
| postgres | `.secrets/postgres/` (initial passwords; dead after `make db-rotate-root`) | host | yes |

Persistent volumes carry the label `io.gold.data=true`. `make down` never
removes volumes; only `make clean-slate` does, after a typed confirmation.

The backend mounts only `backend-app` and `migration-controller` of each
cluster; AirLock only its four roles of each cluster. `make verify` checks it.
