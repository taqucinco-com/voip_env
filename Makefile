GCP_PROJECT ?= voip-env

ENV_FILE := .env
ENV_TEMPLATE := .env.example
SERVICE_ACCOUNT_FILE := signaling/secrets/firebase-service-account.json

ACCESS_SECRET := gcloud secrets versions access latest --project=$(GCP_PROJECT)

NETWORK_INTERFACE ?= en0
FLUTTER_ENV_FILE := flutter/.env.local

# どのPCから実行しても同じサービスを更新するように、サービス名とリージョンを固定する。
# 1回のAPI呼び出しでRealtime Databaseと何度も往復するため、データベースと同じリージョンに置く。
CLOUD_RUN_SERVICE := signaling
CLOUD_RUN_REGION := us-central1
CLOUD_RUN_SERVICE_ACCOUNT := signaling-sa@$(GCP_PROJECT).iam.gserviceaccount.com

CLEANUP_JOB := delete-ended-calls
CLEANUP_INVOKER_NAME := cleanup-invoker
CLEANUP_INVOKER := $(CLEANUP_INVOKER_NAME)@$(GCP_PROJECT).iam.gserviceaccount.com

.PHONY: secret secret-env secret-service-account client-host client-cloud signaling deploy schedule-cleanup

# Secret Managerから秘密情報を取得し、.envとサービスアカウントの鍵を生成する。
# 実行にはgcloudへのログインとroles/secretmanager.secretAccessorが必要。
secret: secret-env secret-service-account

# 一時ファイルに書いてからmvするのは、取得に失敗したときに既存のファイルを壊さないため。
# mktempのファイルは所有者だけが読み書きできる権限（600）で作られ、mv後もそのまま引き継がれる。

# .envが既にあればそれを元にし、TURN_SECRETの行だけを差し替える。
# TURN_HOSTなど開発者ごとに異なる値を、再実行で上書きしないため。
# 値を環境変数でawkに渡すのは、コマンドライン引数だとpsで他のプロセスから見えるため。
secret-env:
	@set -eu; \
	tmp=$$(mktemp); trap 'rm -f "$$tmp"' EXIT; \
	TURN_SECRET=$$($(ACCESS_SECRET) --secret=TURN_SECRET); export TURN_SECRET; \
	if [ -z "$$TURN_SECRET" ]; then echo "エラー: TURN_SECRETが空です" >&2; exit 1; fi; \
	src=$(ENV_TEMPLATE); if [ -f $(ENV_FILE) ]; then src=$(ENV_FILE); fi; \
	awk '/^TURN_SECRET=/ { print "TURN_SECRET=" ENVIRON["TURN_SECRET"]; found = 1; next } \
	  { print } \
	  END { if (!found) print "TURN_SECRET=" ENVIRON["TURN_SECRET"] }' "$$src" > "$$tmp"; \
	mv "$$tmp" $(ENV_FILE); \
	echo "$(ENV_FILE) を生成しました（元: $${src}）"

secret-service-account:
	@set -eu; \
	tmp=$$(mktemp); trap 'rm -f "$$tmp"' EXIT; \
	$(ACCESS_SECRET) --secret=FIREBASE_SERVICE_ACCOUNT_JSON > "$$tmp"; \
	if ! grep -Eq '"type"[[:space:]]*:[[:space:]]*"service_account"' "$$tmp"; then \
	  echo "エラー: FIREBASE_SERVICE_ACCOUNT_JSONがサービスアカウントの鍵ではありません" >&2; exit 1; \
	fi; \
	mkdir -p $(dir $(SERVICE_ACCOUNT_FILE)); \
	mv "$$tmp" $(SERVICE_ACCOUNT_FILE); \
	echo "$(SERVICE_ACCOUNT_FILE) を生成しました"

# モバイルアプリの接続先（SIGNALING_URL）を$(FLUTTER_ENV_FILE)に書き込む。
# アプリには--dart-define-from-fileで渡す。既存のファイルがあれば他の行は残す。
# 引数: $(1) 接続先のURLを持つシェル変数の名前
define write_signaling_url
tmp=$$(mktemp); trap 'rm -f "$$tmp"' EXIT; \
if [ -f $(FLUTTER_ENV_FILE) ]; then grep -v '^SIGNALING_URL=' $(FLUTTER_ENV_FILE) > "$$tmp" || true; fi; \
echo "SIGNALING_URL=$${$(1)}" >> "$$tmp"; \
mv "$$tmp" $(FLUTTER_ENV_FILE); \
echo "接続先を $${$(1)} に設定しました（$(FLUTTER_ENV_FILE)）。アプリの再ビルドが必要です"
endef

# 接続先を、このMacで動かすシグナリングサーバーにする。
# 別のアドレスにする場合は make client-host SIGNALING_HOST=192.168.0.10 のように指定する。
client-host:
	@set -eu; \
	host="$(SIGNALING_HOST)"; \
	if [ -z "$$host" ]; then \
	  host=$$(ipconfig getifaddr $(NETWORK_INTERFACE)) || { \
	    echo "エラー: $(NETWORK_INTERFACE) のIPアドレスを取得できません。NETWORK_INTERFACE=en1 のように指定してください" >&2; exit 1; }; \
	fi; \
	url="http://$$host:3000"; \
	$(call write_signaling_url,url)

# 接続先を、Cloud Runにデプロイしたシグナリングサーバーにする。
client-cloud:
	@set -eu; \
	url=$$(gcloud run services describe $(CLOUD_RUN_SERVICE) --project=$(GCP_PROJECT) --region=$(CLOUD_RUN_REGION) --format='value(status.url)'); \
	if [ -z "$$url" ]; then echo "エラー: $(CLOUD_RUN_SERVICE) のURLを取得できません" >&2; exit 1; fi; \
	$(call write_signaling_url,url)

# シグナリングサーバー（Next.js）をDockerを使わずに起動する。
# Next.jsはsignaling/配下の.envしか読まないため、リポジトリルートの.envを環境変数として渡す。
# シェルのsourceではなくNodeで読み込むのは、値に含まれる記号がシェルに解釈されるのを避けるため。
signaling:
	@if [ ! -f $(ENV_FILE) ]; then echo "エラー: $(ENV_FILE) がありません。先に make secret を実行してください" >&2; exit 1; fi
	@node -e 'process.loadEnvFile("$(ENV_FILE)"); require("child_process").spawn("npm", ["--prefix", "signaling", "run", "dev"], { stdio: "inherit" }).on("exit", (code) => process.exit(code ?? 1))'

# シグナリングサーバーをCloud Runにデプロイする。初回はサービスを作成し、以降は同じサービスを更新する。
# ビルドはCloud Buildで行うため、手元にDockerや.env、鍵ファイルは要らない。
# --no-invoker-iam-checkでCloud Run側の認証を外すのは、モバイルアプリから直接呼び出すため。
# 呼び出し元の確認は、各APIがFirebaseのIDトークンを検証して行う。
# coturnは手元での検証用のため、クラウドにはTURN_HOSTとTURN_SECRETを渡さない。
deploy:
	@set -eu; \
	if ! gcloud auth print-access-token > /dev/null 2>&1; then \
	  echo "エラー: gcloudにログインしていません。gcloud auth login を実行してください" >&2; exit 1; \
	fi; \
	echo "$$(gcloud config get-value account 2> /dev/null) で $(GCP_PROJECT) の $(CLOUD_RUN_SERVICE)（$(CLOUD_RUN_REGION)）にデプロイします"
	gcloud run deploy $(CLOUD_RUN_SERVICE) \
	  --source=signaling \
	  --project=$(GCP_PROJECT) \
	  --region=$(CLOUD_RUN_REGION) \
	  --service-account=$(CLOUD_RUN_SERVICE_ACCOUNT) \
	  --set-env-vars=FIREBASE_DATABASE_URL=https://$(GCP_PROJECT)-default-rtdb.firebaseio.com,CLEANUP_INVOKER=$(CLEANUP_INVOKER) \
	  --clear-secrets \
	  --max-instances=3 \
	  --no-invoker-iam-check

# 終了した通話の記録を1時間ごとに削除するジョブを、Cloud Schedulerに登録する。登録済みの場合は更新する。
# ジョブは専用のサービスアカウントのOIDCトークンを付けてサーバーを呼び出し、サーバーがそれを検証する。
# audienceはsignaling/lib/scheduler-auth.tsの値と一致させる。
# APIの有効化とサービスアカウントの作成は強い権限が必要なため、済んでいる場合は行わない。
schedule-cleanup:
	@set -eu; \
	url=$$(gcloud run services describe $(CLOUD_RUN_SERVICE) --project=$(GCP_PROJECT) --region=$(CLOUD_RUN_REGION) --format='value(status.url)'); \
	if [ -z "$$(gcloud services list --enabled --project=$(GCP_PROJECT) --filter=config.name=cloudscheduler.googleapis.com --format='value(config.name)')" ]; then \
	  gcloud services enable cloudscheduler.googleapis.com --project=$(GCP_PROJECT); \
	fi; \
	if ! gcloud iam service-accounts describe $(CLEANUP_INVOKER) --project=$(GCP_PROJECT) > /dev/null 2>&1; then \
	  gcloud iam service-accounts create $(CLEANUP_INVOKER_NAME) --project=$(GCP_PROJECT) --display-name="Calls cleanup invoker"; \
	fi; \
	action=create; \
	if gcloud scheduler jobs describe $(CLEANUP_JOB) --project=$(GCP_PROJECT) --location=$(CLOUD_RUN_REGION) > /dev/null 2>&1; then action=update; fi; \
	gcloud scheduler jobs $$action http $(CLEANUP_JOB) \
	  --project=$(GCP_PROJECT) \
	  --location=$(CLOUD_RUN_REGION) \
	  --schedule="0 * * * *" \
	  --time-zone=Asia/Tokyo \
	  --uri="$$url/api/maintenance/delete-ended-calls" \
	  --http-method=POST \
	  --oidc-service-account-email=$(CLEANUP_INVOKER) \
	  --oidc-token-audience=signaling-cleanup
