import { applicationDefault, cert, getApps, initializeApp, type App } from "firebase-admin/app";
import { getAuth, type Auth } from "firebase-admin/auth";
import { getDatabase, type Database } from "firebase-admin/database";
import { getMessaging, type Messaging } from "firebase-admin/messaging";

// サービスアカウントの秘密鍵ファイルは signaling/secrets/firebase-service-account.json
// に配置する（.gitignore対象、docker-compose上は ./signaling:/app のマウントで
// コンテナ内にもそのまま反映される）。パスは環境変数で上書き可能にしておく。
const serviceAccountPath =
  process.env.FIREBASE_SERVICE_ACCOUNT_PATH ??
  "./secrets/firebase-service-account.json";

// Cloud Runではサービスに割り当てたサービスアカウントの権限を使い、鍵ファイルを配置しない。
// K_SERVICEはCloud Runが必ず設定する環境変数。
// https://cloud.google.com/run/docs/container-contract#services-env-vars
function getCredential() {
  return process.env.K_SERVICE ? applicationDefault() : cert(serviceAccountPath);
}

// 初期化をモジュールの読み込み時ではなく最初の利用時に行うのは、next buildがルートの
// モジュールを読み込むため。ビルド環境には鍵ファイルもデータベースのURLもない。
// Next.jsの開発サーバーはモジュールを再評価することがあるため、
// 既存appがあればそれを再利用し多重初期化エラーを避ける。
function getAdminApp(): App {
  return (
    getApps()[0] ??
    initializeApp({
      credential: getCredential(),
      databaseURL: process.env.FIREBASE_DATABASE_URL,
    })
  );
}

export function adminAuth(): Auth {
  return getAuth(getAdminApp());
}

export function adminDb(): Database {
  return getDatabase(getAdminApp());
}

export function adminMessaging(): Messaging {
  return getMessaging(getAdminApp());
}
