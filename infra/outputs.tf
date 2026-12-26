output "secret_ids" {
  description = "Terraformで管理しているシークレットのID一覧"
  value       = keys(google_secret_manager_secret.this)
}
