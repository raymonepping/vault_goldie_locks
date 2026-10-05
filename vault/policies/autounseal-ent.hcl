# autounseal-ent — on vault-s. The only thing vault-ent's seal token may do.
path "transit/encrypt/autounseal-ent" {
  capabilities = ["update"]
}

path "transit/decrypt/autounseal-ent" {
  capabilities = ["update"]
}
