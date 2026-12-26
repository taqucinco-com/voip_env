# infra

GCPプロジェクト`voip-env`のインフラをTerraformで管理する。方針は[ADR](../docs/adrs/202612261500-manage-gcp-with-terraform.md)を参照。

## 管理対象

- APIの有効化（IAM、Secret Manager）
- Secret Managerのシークレット（入れ物のみ）
- シークレット単位のIAM（`roles/secretmanager.secretAccessor`）

シークレットの値はTerraformでは管理しない。stateに平文で残るため。

## 前提

```sh
brew install hashicorp/tap/terraform
gcloud auth application-default login
```

## 初回セットアップ

stateを保存するGCSバケットを作る。このバケットはTerraformの管理外で、作成は1回だけ行う。

```sh
gcloud storage buckets create gs://voip-env-tfstate \
  --project=voip-env --location=asia-northeast1 --uniform-bucket-level-access
gcloud storage buckets update gs://voip-env-tfstate --versioning
```

## plan / apply

```sh
cd infra
terraform init
terraform plan
terraform apply
```

`init`で生成される`.terraform.lock.hcl`はコミットする。ローカルとCIで同じproviderバージョンを使うため。

## シークレットの追加

1. `variables.tf`の`secrets`の既定値に追加して`apply`する。

   ```hcl
   default = {
     "turn-secret" = {
       accessor_members = ["serviceAccount:xxx@voip-env.iam.gserviceaccount.com"]
     }
   }
   ```

2. 値を登録する。値を更新するときも同じコマンドで新しいバージョンを追加する。

   ```sh
   printf '%s' "<値>" | gcloud secrets versions add turn-secret --project=voip-env --data-file=-
   ```

   GCPコンソールのSecret Manager画面から登録してもよい。

## GitHub Actionsへの移行

stateはGCSにあるため、移行時にstateを移す必要はない。移行時は次を行う。

1. Workload Identity Federation（pool、GitHub用provider）と、CI用サービスアカウントおよびそのロールをこのTerraformに追加し、ローカルから`apply`する。
2. PRで`plan`、`main`へのマージ後に`apply`するworkflowを追加する。認証はOIDCで行い、サービスアカウントキーは使わない。
