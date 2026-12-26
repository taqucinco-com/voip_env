GCP_PROJECT ?= voip-env

ENV_FILE := .env
ENV_TEMPLATE := .env.example
SERVICE_ACCOUNT_FILE := signaling/secrets/firebase-service-account.json

ACCESS_SECRET := gcloud secrets versions access latest --project=$(GCP_PROJECT)

NETWORK_INTERFACE ?= en0
FLUTTER_ENV_FILE := flutter/.env.local

.PHONY: secret secret-env secret-service-account client-host signaling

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

# モバイルアプリが接続するシグナリングサーバーのアドレスとして、このMacのLAN内IPアドレスを
# $(FLUTTER_ENV_FILE) に書き込む。アプリには--dart-define-from-fileで渡す。
# 別のアドレスにする場合は make client-host SIGNALING_HOST=192.168.0.10 のように指定する。
# 既存のファイルがあればSIGNALING_HOST以外の行は残す。
client-host:
	@set -eu; \
	host="$(SIGNALING_HOST)"; \
	if [ -z "$$host" ]; then \
	  host=$$(ipconfig getifaddr $(NETWORK_INTERFACE)) || { \
	    echo "エラー: $(NETWORK_INTERFACE) のIPアドレスを取得できません。NETWORK_INTERFACE=en1 のように指定してください" >&2; exit 1; }; \
	fi; \
	tmp=$$(mktemp); trap 'rm -f "$$tmp"' EXIT; \
	if [ -f $(FLUTTER_ENV_FILE) ]; then grep -v '^SIGNALING_HOST=' $(FLUTTER_ENV_FILE) > "$$tmp" || true; fi; \
	echo "SIGNALING_HOST=$$host" >> "$$tmp"; \
	mv "$$tmp" $(FLUTTER_ENV_FILE); \
	echo "接続先を $${host} に設定しました（$(FLUTTER_ENV_FILE)）。アプリの再ビルドが必要です"

# シグナリングサーバー（Next.js）をDockerを使わずに起動する。
# Next.jsはsignaling/配下の.envしか読まないため、リポジトリルートの.envを環境変数として渡す。
# シェルのsourceではなくNodeで読み込むのは、値に含まれる記号がシェルに解釈されるのを避けるため。
signaling:
	@if [ ! -f $(ENV_FILE) ]; then echo "エラー: $(ENV_FILE) がありません。先に make secret を実行してください" >&2; exit 1; fi
	@node -e 'process.loadEnvFile("$(ENV_FILE)"); require("child_process").spawn("npm", ["--prefix", "signaling", "run", "dev"], { stdio: "inherit" }).on("exit", (code) => process.exit(code ?? 1))'
