output "ca_certificate" {
  description = "This target's PKI root (goes into the nginx trust bundle)"
  value       = vault_pki_secret_backend_root_cert.root.certificate
}

output "app_roles" {
  description = "The six application AppRoles the rotator keeps valid"
  value       = sort(keys(local.roles))
}

output "rotator_role" {
  value = vault_approle_auth_backend_role.rotator.role_name
}
