# vault-ent — the Vault Enterprise cluster. The app lives in namespace app-production/.
# Auto-unseals through vault-s's Transit key autounseal-ent. Single-node Raft
# (decision D2); a second node only needs its own config with a retry_join
# pointing here.
ui            = true
disable_mlock = true

api_addr     = "https://vault-ent:8200"
cluster_addr = "https://vault-ent:8201"

# Decision D1: the licence is a file, never an environment variable.
license_path = "/vault/license/license.hclic"

# The token is not here: scripts/vault-server.sh exports VAULT_TOKEN from the
# seal agent's sink (preferred) or the bootstrap fallback file.
seal "transit" {
  address     = "https://vault-s:8200"
  key_name    = "autounseal-ent"
  mount_path  = "transit/"
  tls_ca_cert = "/vault/config/tls/ca-chain.pem"
}

listener "tcp" {
  address         = "0.0.0.0:8200"
  tls_cert_file   = "/vault/config/tls/vault.crt"
  tls_key_file    = "/vault/config/tls/vault.key"
  tls_min_version = "tls13"
}

storage "raft" {
  path    = "/vault/file"
  node_id = "vault-ent"
}

log_level = "warn"

# AppRole user lockout, bounded. Vault's default locks a role-id for 15
# minutes after 5 failed logins. Every identity here is a machine whose
# secret-id a rotator replaces within 60s of Vault rejecting it, and whose
# client retries on its own — the default turned that 60s gap into a 15-minute
# outage (found by make rotation-test, 2026-10-05). Secret-ids are random
# UUIDs bound to the gold-internal subnet, so a 30s lockout still stops
# guessing while it never outlasts the repair.
user_lockout "approle" {
  lockout_threshold     = 5
  lockout_duration      = "30s"
  lockout_counter_reset = "30s"
}
