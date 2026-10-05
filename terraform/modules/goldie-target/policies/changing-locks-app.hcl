# changing-locks-app — the application runtime (role backend-app).
path "secret/data/changing-locks/config" {
  capabilities = ["read"]
}

path "transit/encrypt/customer-data" {
  capabilities = ["update"]
}

path "transit/decrypt/customer-data" {
  capabilities = ["update"]
}

path "database/creds/backend-app" {
  capabilities = ["read"]
}

path "pki/issue/backend-app" {
  capabilities = ["create", "update"]
}

path "sys/leases/revoke" {
  capabilities = ["update"]
}
