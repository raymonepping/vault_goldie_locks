# Vault OSS baseline for the Changing the Locks demo.
ui = true
disable_mlock = true

storage "file" {
  path = "/vault/file"
}

listener "tcp" {
  address         = "0.0.0.0:8200"
  cluster_address = "0.0.0.0:8201"
  # Local demonstration only. The host port is bound to 127.0.0.1.
  tls_disable = 1
}

# Addresses advertised to other containers on vault-oss-net.
api_addr     = "http://vault-oss:8200"
cluster_addr = "https://vault-oss:8201"
log_level    = "info"
