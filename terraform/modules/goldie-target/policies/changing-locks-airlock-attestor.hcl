# changing-locks-airlock-attestor — create-only: writes the immutable proof.
path "secret/data/changing-locks/airlock-proof/*" {
  capabilities = ["create"]
}
