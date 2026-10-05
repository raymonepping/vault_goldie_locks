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
    path = "../../.secrets/terraform/vault-oss.tfstate"
  }
}

# vault-oss, root namespace. Address, CA and token come from the environment
# (VAULT_ADDR, VAULT_CACERT, VAULT_TOKEN), exported by scripts/tf.sh. Never
# run terraform here directly.
provider "vault" {}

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

# The file audit device is owned by scripts/vault-bootstrap.sh: it has to
# exist before anything else (Terraform included) talks to the node.

module "target" {
  source         = "../modules/goldie-target"
  label          = "oss"
  ca_common_name = "Changing the Locks OSS Root CA"
  ca_issuer_name = "oss-root-ca"
  network_cidr   = var.network_cidr
  db_name        = var.db_name
  mgmt_user      = var.mgmt_user
  mgmt_password  = var.mgmt_password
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
