variable "project_id" {
  description = "管理対象のGCPプロジェクトID"
  type        = string
  default     = "voip-env"
}

variable "region" {
  description = "リソースの既定リージョン"
  type        = string
  default     = "asia-northeast1"
}

# シークレットの定義。キーがsecret_idになる。
# CIからも同じ構成でplanできるよう、定義はこの既定値（コミット対象）に書く。
# 値（バージョン）はstateに平文で残るためTerraformでは扱わず、README.mdの手順で手動登録する。
variable "secrets" {
  description = "Secret Managerに作るシークレットと、参照を許可するmemberの一覧"
  type = map(object({
    # 例: "serviceAccount:xxx@voip-env.iam.gserviceaccount.com", "user:someone@example.com"
    accessor_members = optional(list(string), [])
  }))
  default = {}
}
