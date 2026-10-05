# changing-locks-airlock-reader — AirLock reads the static source.
path "secret/metadata/changing-locks/static" {
  capabilities = ["read", "list"]
}
path "secret/metadata/changing-locks/static/*" {
  capabilities = ["read", "list"]
}
path "secret/data/changing-locks/static/*" {
  capabilities = ["read"]
}
