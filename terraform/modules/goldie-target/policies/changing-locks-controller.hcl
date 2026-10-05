# changing-locks-controller — the migration controller (role migration-controller).
path "secret/data/changing-locks/migration" {
  capabilities = ["create", "read", "update"]
}
path "secret/data/changing-locks/airlock-proof/*" {
  capabilities = ["read"]
}
