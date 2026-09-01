# Phase 2: Vault Enterprise landing zone

Vault Enterprise is the existing Vault Reference primary cluster. Goldie Locks uses a dedicated
`app-production/` namespace while leaving the cluster and other tenants unchanged.

| Setting | Value |
|---|---|
| Reference project | `/Users/raymon.epping/Documents/VSC/Personal/vault_reference` |
| Host endpoint | `http://127.0.0.1:8210` |
| Container endpoint | `http://vault-haproxy:8210` |
| Docker network | `vault-reference-net` |
| Namespace | `app-production/` |

Port 8210 is the Reference stack HAProxy endpoint. Goldie Locks never targets a specific Vault node.

## Provision

Start the Reference stack according to its own runbook, then run:

```bash
./scripts/provision-enterprise-target.sh
```

Provisioning creates or reconciles the namespace-local KV v2, Transit, PKI, Database, AppRole,
application configuration, runtime role, migration-controller role, and four AirLock roles. The
Reference root token is used only by the host-side provisioning script and is not copied into this
project.

## Validate

```bash
./scripts/verify-airlock-policies.sh
```

The frontend's **Validate connection** action is the Enterprise target verifier: it authenticates
the namespace-scoped clients and refreshes target status without changing the active authority.

## Safety invariant

Forward or reverse migration may deactivate only this application's client. No Goldie Locks action
may stop, seal, rekey, delete, disable, or retire Vault Enterprise, its namespace, its engines, or
its data. This remains true even after the application has returned to OSS.

This project demonstrates namespaces as the implemented Enterprise isolation feature. It does not
claim to implement Control Groups, Sentinel, quotas, HSM integration, or Enterprise replication.
