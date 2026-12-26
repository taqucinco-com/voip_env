# GCPプロジェクトのインフラをTerraformで管理する

## 状況

GCPプロジェクト`voip-env`のSecret Managerと、各シークレットに付与するIAM権限をコードで管理したい。目的は、変更をレビュー可能にすることと、手作業による設定のずれをなくすこと。

## 決定

- `infra/`ディレクトリでTerraformを使って管理する。対象はプロジェクト`voip-env`のみで、環境分割はしない。
- stateはGCSバケット`voip-env-tfstate`（バージョニング有効）に保存する。ローカルとCIでstateを共有でき、将来GitHub Actionsへ移行するときにstateを移す必要がないため。バケット自体は、循環を避けるためTerraformの管理外とする。
- 当面は`plan`と`apply`をローカルから手動で実行する。
- シークレットは入れ物とIAMだけをTerraformで管理し、値は`gcloud`かGCPコンソールで手動登録する。値をTerraformで持つとstateに平文で残り、値をどこかのファイルに保持する必要も生じるため。
- 権限はプロジェクト単位ではなく、シークレット単位のIAMで付与する（最小権限）。リソースには加算型の`google_secret_manager_secret_iam_member`を使い、Terraform外で付与された権限を上書きしない。

## 影響

- シークレットを追加するには、Terraformでの`apply`と値の手動登録の2段階が必要になる。
- GitHub Actionsへ移行するときは、Workload Identity Federationと、CI用サービスアカウントの定義を追加する。
