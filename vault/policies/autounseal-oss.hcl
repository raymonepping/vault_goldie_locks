# autounseal-oss — on vault-s. The only thing vault-oss's seal token may do.
path "transit/encrypt/autounseal-oss" {
  capabilities = ["update"]
}

path "transit/decrypt/autounseal-oss" {
  capabilities = ["update"]
}
