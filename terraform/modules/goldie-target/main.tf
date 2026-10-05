# terraform/modules/goldie-target — everything one trust target needs: the
# four engines, the PKI root, the Transit key, the database role, the seven
# policies, the six application AppRoles and the rotator that keeps their
# secret-ids valid. Instantiated twice: vault-oss (root namespace) and
# vault-ent (namespace app-production, through an aliased provider).
#
# KV data (config, the static versions, migration state) is not here:
# it is application state, seeded create-only by scripts/vault-seed.sh.

# ── Engines ───────────────────────────────────────────────────────────────────

resource "vault_mount" "kv" {
  path        = "secret"
  type        = "kv"
  options     = { version = "2" }
  description = "Application config, static KV (AirLock), migration state, AirLock proofs"
}

resource "vault_mount" "transit" {
  path = "transit"
  type = "transit"
}

# Independent and non-exportable on each side: records move by decrypt and
# re-encrypt in process memory, never by rewrap or key export.
resource "vault_transit_secret_backend_key" "customer_data" {
  backend                = vault_mount.transit.path
  name                   = "customer-data"
  type                   = "aes256-gcm96"
  exportable             = false
  allow_plaintext_backup = false
}

resource "vault_mount" "pki" {
  path                  = "pki"
  type                  = "pki"
  max_lease_ttl_seconds = 315360000 # 87600h: the root's own lifetime
}

resource "vault_pki_secret_backend_root_cert" "root" {
  backend     = vault_mount.pki.path
  type        = "internal"
  common_name = var.ca_common_name
  issuer_name = var.ca_issuer_name
  ttl         = "87600h"
}

resource "vault_pki_secret_backend_role" "backend_app" {
  backend            = vault_mount.pki.path
  name               = "backend-app"
  allowed_domains    = ["backend.local"]
  allow_subdomains   = true
  allow_bare_domains = true
  max_ttl            = 259200 # 72h
  depends_on         = [vault_pki_secret_backend_root_cert.root]
}

# ── Database ──────────────────────────────────────────────────────────────────
# sslmode=disable: PostgreSQL and the Vaults share the internal Podman network
# in this lab. A production deployment uses verify-full.

resource "vault_mount" "database" {
  path = "database"
  type = "database"
}

resource "vault_database_secret_backend_connection" "postgresql" {
  backend       = vault_mount.database.path
  name          = "postgresql"
  allowed_roles = ["backend-app"]

  postgresql {
    connection_url    = "postgresql://{{username}}:{{password}}@${var.postgres_host}/${var.db_name}?sslmode=disable"
    username          = var.mgmt_user
    password          = var.mgmt_password
    username_template = var.username_template
  }

  lifecycle {
    # After `make db-rotate-root` only Vault knows the password. Terraform
    # must never write the stale initial value back.
    ignore_changes = [postgresql[0].password]
  }
}

resource "vault_database_secret_backend_role" "backend_app" {
  backend = vault_mount.database.path
  name    = "backend-app"
  db_name = vault_database_secret_backend_connection.postgresql.name
  creation_statements = [
    "CREATE ROLE \"{{name}}\" WITH LOGIN PASSWORD '{{password}}' VALID UNTIL '{{expiration}}';",
    "GRANT CONNECT ON DATABASE ${var.db_name} TO \"{{name}}\";",
    "GRANT USAGE ON SCHEMA public TO \"{{name}}\";",
    "GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO \"{{name}}\";",
    "GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO \"{{name}}\";",
  ]
  revocation_statements = [
    # The backend drains a pool before it revokes the lease; a session that
    # is still open (a crash, a verify probe) is ended so the role can go.
    "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE usename = '{{name}}';",
    "REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA public FROM \"{{name}}\";",
    "REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public FROM \"{{name}}\";",
    "REVOKE USAGE ON SCHEMA public FROM \"{{name}}\";",
    "REVOKE CONNECT ON DATABASE ${var.db_name} FROM \"{{name}}\";",
    "DROP ROLE IF EXISTS \"{{name}}\";",
  ]
  default_ttl = 3600  # 1h
  max_ttl     = 14400 # 4h
}

# ── Policies ──────────────────────────────────────────────────────────────────

locals {
  # role → token policy, token TTL (= max TTL except backend-app)
  roles = {
    "backend-app"          = { policy = "changing-locks-app", ttl = 3600, max_ttl = 14400 }
    "migration-controller" = { policy = "changing-locks-controller", ttl = 3600, max_ttl = 3600 }
    "airlock-reader"       = { policy = "changing-locks-airlock-reader", ttl = 600, max_ttl = 600 }
    "airlock-writer"       = { policy = "changing-locks-airlock-writer", ttl = 600, max_ttl = 600 }
    "airlock-verifier"     = { policy = "changing-locks-airlock-verifier", ttl = 600, max_ttl = 600 }
    "airlock-attestor"     = { policy = "changing-locks-airlock-attestor", ttl = 600, max_ttl = 600 }
  }
}

resource "vault_policy" "role" {
  for_each = { for r in local.roles : r.policy => r.policy }
  name     = each.key
  policy   = file("${path.module}/policies/${each.key}.hcl")
}

# ── AppRole ───────────────────────────────────────────────────────────────────

resource "vault_auth_backend" "approle" {
  type        = "approle"
  path        = "approle"
  description = "Goldie Locks machine identities"
}

resource "vault_approle_auth_backend_role" "app" {
  for_each       = local.roles
  backend        = vault_auth_backend.approle.path
  role_name      = each.key
  token_policies = [vault_policy.role[each.value.policy].name]
  token_ttl      = each.value.ttl
  token_max_ttl  = each.value.max_ttl
  # Reusable for 24h while the tokens stay short-lived; the rotator replaces
  # it below 1/3 of the life Vault reports, so none is ever this old.
  secret_id_ttl         = var.secret_id_ttl
  secret_id_num_uses    = 0
  token_bound_cidrs     = [var.network_cidr]
  secret_id_bound_cidrs = [var.network_cidr]
}

# ── The rotator's identity ────────────────────────────────────────────────────
# The one machine credential a human (make rotator-bootstrap) hands over on
# this target. It may only manage the six roles' secret-ids: read the role-id,
# issue, look up and destroy secret-ids. It can read no secret.

resource "vault_policy" "rotator" {
  name = "goldie-rotator"
  policy = join("\n", [for r in keys(local.roles) : <<-EOT
    path "auth/approle/role/${r}/role-id" {
      capabilities = ["read"]
    }
    path "auth/approle/role/${r}/secret-id" {
      capabilities = ["create", "update"]
    }
    path "auth/approle/role/${r}/secret-id/lookup" {
      capabilities = ["create", "update"]
    }
    path "auth/approle/role/${r}/secret-id-accessor/destroy" {
      capabilities = ["create", "update"]
    }
  EOT
  ])
  depends_on = [vault_approle_auth_backend_role.app]
}

resource "vault_approle_auth_backend_role" "rotator" {
  backend   = vault_auth_backend.approle.path
  role_name = "goldie-rotator"
  # Plus default: the rotator revokes its own token after every pass.
  token_policies = [vault_policy.rotator.name]
  token_ttl      = 300
  token_max_ttl  = 600
  # Lab: the bootstrap credential does not expire; make agents-recover
  # re-issues it if it is ever destroyed.
  secret_id_ttl         = 0
  token_bound_cidrs     = [var.network_cidr]
  secret_id_bound_cidrs = [var.network_cidr]
}
