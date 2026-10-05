# changing-locks-airlock-verifier — AirLock re-reads the destination to verify.
path "secret/metadata/changing-locks/static" {
  capabilities = ["read", "list"]
}
path "secret/metadata/changing-locks/static/*" {
  capabilities = ["read", "list"]
}
path "secret/data/changing-locks/static/*" {
  capabilities = ["read"]
}
