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
    path = "../../.secrets/terraform/vault-ent.tfstate"
  }
}

# vault-ent, root namespace: only the namespace itself is created here.
# Address, CA and token come from scripts/tf.sh.
provider "vault" {}

variable "namespace" {
  type = string
}
variable "network_cidr" {
  type = string
}
variable "db_name" {
  type = string
}
variable "mgmt_user" {
  type = string
}
variable "mgmt_password" {
  type      = string
  sensitive = true
}

# Everything the application uses lives in this namespace. Enterprise is
# never retired: no workflow of the app removes it, its engines or its data.
resource "vault_namespace" "app" {
  path = var.namespace
}

# The same provider, scoped to the namespace. `path` is a configured value,
# so it is known at plan time even before the namespace exists.
provider "vault" {
  alias     = "app"
  namespace = vault_namespace.app.path
}

module "target" {
  source         = "../modules/goldie-target"
  providers      = { vault = vault.app }
  label          = "ent"
  ca_common_name = "Changing the Locks Enterprise Root CA"
  ca_issuer_name = "enterprise-root-ca"
  network_cidr   = var.network_cidr
  db_name        = var.db_name
  mgmt_user      = var.mgmt_user
  mgmt_password  = var.mgmt_password
  # Enterprise-issued database users are recognisable in pg_roles.
  username_template = "{{ printf \"v-ent-%s-%s-%s\" (.RoleName | truncate 12) (random 8) (unix_time) | truncate 63 }}"
}

output "ca_certificate" {
  value = module.target.ca_certificate
}
output "app_roles" {
  value = module.target.app_roles
}
output "rotator_role" {
  value = module.target.rotator_role
}
