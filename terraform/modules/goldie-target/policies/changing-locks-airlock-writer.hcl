# changing-locks-airlock-writer — AirLock writes the static destination.
path "secret/data/changing-locks/static/*" {
  capabilities = ["create", "update"]
}
path "secret/metadata/changing-locks/static/*" {
  capabilities = ["create", "update"]
}
