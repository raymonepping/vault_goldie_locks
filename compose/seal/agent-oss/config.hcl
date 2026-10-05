# Seal agent for vault-oss: identity seal-oss on vault-s. Keeps the Transit seal
# token fresh in the `seal-token-oss` volume; vault-oss reads it at process start
# (scripts/vault-server.sh). The seal rotator keeps the secret-id valid.
pid_file = "/tmp/pidfile"

vault {
  address = "https://vault-s:8200"
  ca_cert = "/vault/tls/ca-chain.pem"
}

auto_auth {
  method "approle" {
    mount_path  = "auth/approle"
    min_backoff = "2s"
    max_backoff = "30s"
    config = {
      role_id_file_path                   = "/run/approle/seal-oss/role-id"
      secret_id_file_path                 = "/run/approle/seal-oss/secret-id"
      remove_secret_id_file_after_reading = false
    }
  }

  sink "file" {
    config = {
      path = "/vault/secrets/transit-token"
      # vault-oss runs as 100:1000, like this agent.
      mode = 0640
    }
  }
}
