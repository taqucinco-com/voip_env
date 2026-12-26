This is a [Next.js](https://nextjs.org) project bootstrapped with [`create-next-app`](https://nextjs.org/docs/app/api-reference/cli/create-next-app).

## Getting Started

First, run the development server:

```bash
npm run dev
# or
yarn dev
# or
pnpm dev
# or
bun dev
```

Open [http://localhost:3000](http://localhost:3000) with your browser to see the result.

You can start editing the page by modifying `app/page.tsx`. The page auto-updates as you edit the file.

This project uses [`next/font`](https://nextjs.org/docs/app/building-your-application/optimizing/fonts) to automatically optimize and load [Geist](https://vercel.com/font), a new font family for Vercel.

## Learn More

To learn more about Next.js, take a look at the following resources:

- [Next.js Documentation](https://nextjs.org/docs) - learn about Next.js features and API.
- [Learn Next.js](https://nextjs.org/learn) - an interactive Next.js tutorial.

You can check out [the Next.js GitHub repository](https://github.com/vercel/next.js) - your feedback and contributions are welcome!

## Deploy on Vercel

The easiest way to deploy your Next.js app is to use the [Vercel Platform](https://vercel.com/new?utm_medium=default-template&filter=next.js&utm_source=create-next-app&utm_campaign=create-next-app-readme) from the creators of Next.js.

Check out our [Next.js deployment documentation](https://nextjs.org/docs/app/building-your-application/deploying) for more details.

管理画面を想定。

```sh
ipconfig getifaddr en0
```
でLAN内Ipアドレスを取得できる。

## Signaling API

通話シグナリング用のバックエンドAPI。データ設計の詳細は[ルートREADME](../README.md#realtime-database)、経緯は`docs/adrs/`を参照。

### 環境変数

`.env`（リポジトリルート）に設定し、`docker-compose.yml`経由でこのコンテナに渡す。

- `FIREBASE_DATABASE_URL`: 例 `https://voip-env-default-rtdb.firebaseio.com`
- `TURN_HOST`（任意）: 手元のcoturnを使う場合のホスト:ポート。例 `192.168.x.x:3478`（上記の`ipconfig getifaddr en0`で自分のLAN内IPを確認する）。設定しない場合は、Googleの公開STUNサーバーだけを使う
- `TURN_SECRET`: coturnと共有する時限認証シークレット（`coturn/README.md`参照）。`TURN_HOST`を設定する場合に必要

### サービスアカウント（Firebase Admin SDK）

1. Firebase Console → プロジェクトの設定 → サービスアカウント → 「新しい秘密鍵の生成」でJSONをダウンロード
2. `signaling/secrets/firebase-service-account.json`に配置する（`.gitignore`対象。コミットしない）

### 起動方法

```sh
# Next.js単体をローカルで動かす場合
npm install
npm run dev

# Docker Compose（coturnも含めて動かす場合。ルートディレクトリで実行）
cd ..
docker compose up -d signaling coturn
```

### Cloud Runへのデプロイ

リポジトリルートで以下を実行する。初回は`signaling`サービスを作成し、以降は同じサービスを更新する（URLは変わらない）。

```sh
gcloud auth login
make deploy
```

ビルドはCloud Buildで行うため、手元にDockerや`.env`、サービスアカウントの鍵は不要。Cloud Run上では、割り当てたサービスアカウント（`signaling-sa`）の権限でFirebaseに接続する。

実行するアカウントには以下のロールが必要。

| ロール | 対象 | 用途 |
| --- | --- | --- |
| `roles/run.sourceDeveloper` | プロジェクト | ソースコードからのデプロイ |
| `roles/run.admin` | プロジェクト | サービスを外部から呼び出せるようにする設定 |
| `roles/serviceusage.serviceUsageConsumer` | プロジェクト | プロジェクトのAPIの利用 |
| `roles/iam.serviceAccountUser` | `signaling-sa` | `signaling-sa`を割り当てたデプロイ |

サービスアカウントには以下のロールが必要。

| サービスアカウント | ロール | 対象 | 用途 |
| --- | --- | --- | --- |
| `signaling-sa` | `roles/firebasedatabase.admin`、`roles/firebaseauth.admin`、`roles/firebasecloudmessaging.admin` | プロジェクト | Firebaseへの接続、着信の通知 |
| Compute Engineのデフォルト | `roles/run.builder` | プロジェクト | Cloud Buildでのビルド |

coturnは手元での検証用のため、Cloud Runには`TURN_HOST`と`TURN_SECRET`を渡さない。

### 終了した通話の記録の削除

`calls/{roomId}`は通話が終わっても残るため、Cloud Schedulerが1時間ごとに`/api/maintenance/delete-ended-calls`を呼び出し、終了（`status: "ended"`）から1時間以上たった記録を削除する。設計の理由は`docs/adrs/202612262008-delete-ended-calls-by-scheduled-batch.md`を参照。

検索に`database.rules.json`の`.indexOn`を使うため、先に下記の「Realtime Databaseルールのデプロイ」を行う。設定がないと、呼び出しはエラーになる。

ジョブの登録は、デプロイ後に1回だけリポジトリルートで実行する。実行間隔などを変えた場合は、もう一度実行すると更新される。

```sh
make schedule-cleanup

# すぐに実行して動作を確認する
gcloud scheduler jobs run delete-ended-calls --project=voip-env --location=us-central1
```

`calling`や`active`の記録は対象外。片方のアプリが強制終了した場合は相手のアプリが通話を終わらせるが、双方が同時に終了した場合などは残るため、ルートのREADMEの「確認フロー」の手順で手動で戻す。

### アクセスログの確認

Cloud Runへのリクエストは、クライアントのIPアドレスも含めてCloud Loggingに自動で記録される。閲覧には`roles/logging.viewer`か、同じ権限を含むロール（`roles/firebase.admin`など）が必要。

```sh
gcloud logging read 'resource.type="cloud_run_revision" AND resource.labels.service_name="signaling" AND logName:"run.googleapis.com%2Frequests"' \
  --project=voip-env --limit=20 --freshness=1h \
  --format='table(timestamp.date(tz=LOCAL), httpRequest.remoteIp, httpRequest.requestMethod, httpRequest.status, httpRequest.requestUrl)'
```

ブラウザでは、[Cloud Runのコンソール](https://console.cloud.google.com/run?project=voip-env)で`signaling`の「ログ」タブを開く。

記録されるIPアドレスは端末自身のものではなく、ルーターの外側のグローバルIPアドレス。複数の端末が同じIPアドレスになることも、同じ端末のIPアドレスが変わることもあるため、IPアドレスだけでは端末やユーザーを特定できない。

### APIエンドポイント

いずれも`Authorization: Bearer <Firebase IDトークン>`ヘッダーが必要。

| メソッド | パス                        | 用途                                                             |
| -------- | --------------------------- | ---------------------------------------------------------------- |
| POST     | `/api/calls/start`          | 発信。body: `{ "calleeUid": string, "groupId": string, "mode"?: "voip" \| "manual" }`（省略時は`manual`）          |
| POST     | `/api/calls/[roomId]/accept`| 応答（`calling` → `active`）                                     |
| POST     | `/api/calls/[roomId]/end`   | 終了（拒否/発信取消/通話終了を1本に統合。理由はサーバー側で導出）。body: `{ "onlyWhileCalling"?: boolean }`（`true`の場合、呼び出し中でなければ何もしない） |
| POST     | `/api/calls/[roomId]/offer` | Offerの送信（callerのみ）。body: `{ "sdp": string }`             |
| POST     | `/api/calls/[roomId]/answer`| Answerの送信（calleeのみ）。body: `{ "sdp": string }`            |
| POST     | `/api/calls/[roomId]/ice-candidates` | ICE Candidateの送信（1件ずつ）。body: `{ "candidate": string, "sdpMid"?: string, "sdpMLineIndex"?: number }` |
| PUT      | `/api/devices/[deviceId]`   | 着信を受ける端末の登録。body: `{ "token": string, "platform": "android" }` |
| DELETE   | `/api/devices/[deviceId]`   | 端末の登録の削除                                                 |

`mode`が`voip`の通話では、`start`で着信者のすべての端末に着信を、応答や終了で呼び出しが終わると鳴り止ませる知らせを、FCMの高優先度データメッセージで送る。

`/api/maintenance/delete-ended-calls`はCloud Scheduler専用で、Firebase IDトークンでは呼び出せない。

相手が送ったOffer/Answer/ICE Candidateは、クライアントが`calls/{roomId}`を監視して受け取る。

### Realtime Databaseルールのデプロイ

このディレクトリの`database.rules.json`を反映するには、`signaling/`で`firebase` CLIを使う。`firebase.json`は.gitignore対象のため、初回に作成する。

```sh
# 初回のみ
firebase login
firebase init database
# → 既存プロジェクト voip-env を選択
# → ルールファイルの参照先は database.rules.json を指定し、上書きの確認には「No」と答える

# データーベースインスタンスの存在確認
firebase database:instances:list --project=voip-env

# データを確認
firebase database:get / --project=voip-env --pretty

# ルールをデプロイ
firebase deploy --only database --project=voip-env

# デプロイしたルールを確認
firebase database:get /.settings/rules --project=voip-env
```

`.firebaserc`はリポジトリルートに置く運用のため、`firebase init`実行時にこのディレクトリに生成された場合はリポジトリルートへ移動するか、`firebase deploy --project voip-env`のようにプロジェクトを明示する。

## Service Accountへの権限付与

| サービス       | 用途                                                                       | 必要なIAMロール                    | ロールID                          |
| -------------- | -------------------------------------------------------------------------- | ----------------------------------- | ----------------------------------- |
| Realtime DB    | ルーム作成、SDP/ICEの書き込み、セキュリティルールをバイパスした読み書き     | Firebase Realtime Database 管理者   | `roles/firebasedatabase.admin`      |
| Firebase Auth  | クライアントから送られたID Tokenの検証、カスタムトークン発行、ユーザー検索  | Firebase Authentication 管理者      | `roles/firebaseauth.admin`          |
| FCM (Push通知) | 着信の通知 | Firebase Cloud Messaging 管理者 | `roles/firebasecloudmessaging.admin` |

## データセット

```sh
## groups/group_test1/members に uid のリストjsonデータを書き込む
firebase database:set /groups/group_test1/members {jsonファイル} --project=voip-env

## 書き出した内容を確認する
firebase database:get /groups/group_test1 --project=voip-env --pretty
```

```json
{
  "suyM...": true,
  "yWo7...": true
}
```
