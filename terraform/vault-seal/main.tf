terraform {
  required_version = ">= 1.5.0"
  required_providers {
    vault = {
      source  = "hashicorp/vault"
      version = "~> 4.0"
    }
  }
  # State holds secrets; it lives outside the code tree, mode 0600.
  backend "local" {
    path = "../../.secrets/terraform/vault-seal.tfstate"
  }
}

# vault-s, with its root token (lab): exported by scripts/tf.sh.
provider "vault" {}

variable "network_cidr" {
  description = "Subnet of gold-internal; seal-plane identities may only log in from it"
  type        = string
}

# vault-s configuration beyond what scripts/vault-bootstrap.sh creates.
#
# The bootstrap owns what must exist before vault-oss or vault-ent can ever
# start: the transit mount, the keys autounseal-oss and autounseal-ent, their
# policies, the audit device and the fallback tokens. They are deliberately
# NOT managed here, so a `terraform destroy` of this root can never take the
# seal away from a node.

resource "vault_auth_backend" "approle" {
  type        = "approle"
  path        = "approle"
  description = "Seal-plane machine identities (seal rotator, seal agents)"
  # AppRole caps secret-ids at the mount's maximum; vault-s's is 768h (32
  # days), below the 90 days the seal roles declare.
  tune {
    default_lease_ttl = "1h"
    max_lease_ttl     = "2160h"
  }
}

# One identity per node (decision D7): the Transit seal token each node
# starts with, kept fresh by gold-seal-agent-<cluster>.
resource "vault_approle_auth_backend_role" "seal" {
  for_each  = toset(["oss", "ent"])
  backend   = vault_auth_backend.approle.path
  role_name = "seal-${each.key}"
  # Written by the bootstrap: encrypt/decrypt on transit/autounseal-<cluster> only.
  token_policies = ["autounseal-${each.key}"]
  # Periodic: lives as long as something renews it. The agent renews the one
  # in its sink, and the node's seal renews the one it started with, so a
  # token that was replaced in the sink keeps working until the node restarts.
  token_period          = 86400
  secret_id_ttl         = 7776000 # 90 days; the seal rotator renews at 1/3
  token_bound_cidrs     = [var.network_cidr]
  secret_id_bound_cidrs = [var.network_cidr]
}

resource "vault_policy" "seal_rotator" {
  name = "seal-rotator"
  policy = join("\n", [for r in vault_approle_auth_backend_role.seal : <<-EOT
    # keeps ${r.role_name}'s secret-id valid. Nothing else.
    path "auth/approle/role/${r.role_name}/role-id" {
      capabilities = ["read"]
    }
    path "auth/approle/role/${r.role_name}/secret-id" {
      capabilities = ["create", "update"]
    }
    path "auth/approle/role/${r.role_name}/secret-id/lookup" {
      capabilities = ["create", "update"]
    }
    path "auth/approle/role/${r.role_name}/secret-id-accessor/destroy" {
      capabilities = ["create", "update"]
    }
  EOT
  ])
}

# The seal plane's one handed-over credential (make rotator-bootstrap).
resource "vault_approle_auth_backend_role" "seal_rotator" {
  backend               = vault_auth_backend.approle.path
  role_name             = "seal-rotator"
  token_policies        = [vault_policy.seal_rotator.name]
  token_ttl             = 300
  token_max_ttl         = 600
  secret_id_ttl         = 0
  token_bound_cidrs     = [var.network_cidr]
  secret_id_bound_cidrs = [var.network_cidr]
}
