locals {
  required_apis = [
    "iam.googleapis.com",
    "secretmanager.googleapis.com",
  ]

  # secrets × accessor_members を平坦化し、IAM memberリソースのfor_eachキーにする。
  secret_accessors = merge([
    for secret_id, cfg in var.secrets : {
      for member in cfg.accessor_members :
      "${secret_id}/${member}" => {
        secret_id = secret_id
        member    = member
      }
    }
  ]...)
}

resource "google_project_service" "required" {
  for_each = toset(local.required_apis)

  service = each.key
  # destroyしてもAPIは無効化しない。Terraform外のリソースが同じAPIに依存している可能性があるため。
  disable_on_destroy = false
}

# シークレットの入れ物。値は`gcloud secrets versions add`で登録する。
resource "google_secret_manager_secret" "this" {
  for_each = var.secrets

  secret_id = each.key

  replication {
    auto {}
  }

  depends_on = [google_project_service.required]
}

# シークレット単位で参照権限を付与する（最小権限）。
# _iam_memberは加算型で、Terraform外で付与された既存の権限を上書きしない。
resource "google_secret_manager_secret_iam_member" "accessor" {
  for_each = local.secret_accessors

  secret_id = google_secret_manager_secret.this[each.value.secret_id].id
  role      = "roles/secretmanager.secretAccessor"
  member    = each.value.member
}
