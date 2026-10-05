# Phase 2: Vault Enterprise landing zone

Vault Enterprise is this repository's own `vault-ent` node (Vault Enterprise 2.0.4, single-node
Raft, auto-unsealed through vault-s). Goldie Locks uses a dedicated `app-production/` namespace and
never touches the root namespace's data. Until 2026-10-05 the Enterprise side was vault_reference's
primary cluster; the stack is now self-contained.

| Setting | Value |
|---|---|
| Host endpoint | `https://localhost:8230` (lab CA) |
| Container endpoint | `https://vault-ent:8200` on `gold-internal` |
| Namespace | `app-production/` |
| Licence | `.secrets/vault/license.hclic`, mounted read-only, named by `license_path` (`make license`) |

## Provision

```bash
make tf-ent     # namespace + the goldie-target module inside it
make seed       # KV data, create-only
```

`terraform/vault-ent` creates the namespace and applies the same module as vault-oss through a
provider scoped to `app-production/`: KV v2, Transit, PKI, Database (usernames `v-ent-…`), the
runtime role, the migration-controller role, the four AirLock roles and the rotator role.
`make bootstrap` does all of this on a first run.

## Validate

```bash
make verify     # sections vault, database, identity, app
```

The frontend's **Validate connection** action is the Enterprise target verifier: it authenticates
the namespace-scoped clients and refreshes target status without changing the active authority.

## Safety invariant

Forward or reverse migration may deactivate only this application's client. No Goldie Locks action
may stop, seal, rekey, delete, disable, or retire Vault Enterprise, its namespace, its engines, or
its data. This remains true even after the application has returned to OSS.

This project demonstrates namespaces as the implemented Enterprise isolation feature. It does not
claim to implement Control Groups, Sentinel, quotas, HSM integration, or Enterprise replication.
