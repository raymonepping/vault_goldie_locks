# vault-s — the Transit auto-unseal provider for both clusters. Shamir seal
# (1-of-1): it is the one node a human (or `make unseal`) unseals after every
# cold start. It holds two keys, autounseal-oss and autounseal-ent: the two
# clusters share this server, never a key or a token (decision D7).
ui            = false
disable_mlock = true

api_addr     = "https://vault-s:8200"
cluster_addr = "https://vault-s:8201"

default_lease_ttl = "1h"
max_lease_ttl     = "768h"

listener "tcp" {
  address         = "0.0.0.0:8200"
  tls_cert_file   = "/vault/config/tls/vault.crt"
  tls_key_file    = "/vault/config/tls/vault.key"
  tls_min_version = "tls13"
}

storage "raft" {
  path    = "/vault/file"
  node_id = "vault-s"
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
