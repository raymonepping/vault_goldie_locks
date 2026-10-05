variable "label" {
  description = "Which side this is: oss or ent. Names the PKI root and the rotator role"
  type        = string
  validation {
    condition     = contains(["oss", "ent"], var.label)
    error_message = "label must be oss or ent."
  }
}

variable "ca_common_name" {
  description = "Common name of this target's PKI root"
  type        = string
}

variable "ca_issuer_name" {
  description = "Issuer name of this target's PKI root"
  type        = string
}

variable "network_cidr" {
  description = "Subnet of gold-internal; every AppRole here only works from it (scripts/tf.sh reads it from Podman)"
  type        = string
}

variable "postgres_host" {
  description = "PostgreSQL host:port as the Vault node sees it"
  type        = string
  default     = "postgres:5432"
}

variable "db_name" {
  type    = string
  default = "changing_locks"
}

variable "mgmt_user" {
  description = "This Vault's PostgreSQL management user (CREATEROLE, not superuser)"
  type        = string
}

variable "mgmt_password" {
  description = "Its initial password; only used when the connection is created (scripts/tf.sh)"
  type        = string
  sensitive   = true
}

variable "username_template" {
  description = "Database username template; null keeps Vault's default"
  type        = string
  default     = null
}

variable "secret_id_ttl" {
  description = "Lifetime of every application secret-id, in seconds. The rotator renews at 1/3 left"
  type        = number
  default     = 86400 # 24h: the project's security model
}
