import { createHmac } from "crypto";

const CREDENTIAL_TTL_SECONDS = 3600;

// 端末が自分のグローバルIPアドレスを調べるための公開サーバー。音声は経由しない。
const PUBLIC_STUN_URL = "stun:stun.l.google.com:19302";

export type IceServer = {
  urls: string;
  username?: string;
  credential?: string;
};

// coturnは手元での検証用のため、TURN_HOSTを設定した場合だけ加える。
// 設定しない場合、端末同士が直接つながらないネットワークでは通話できない。
export function buildIceServers(uid: string): IceServer[] {
  const publicStun: IceServer = { urls: PUBLIC_STUN_URL };
  const host = process.env.TURN_HOST;
  if (!host) {
    return [publicStun];
  }

  const secret = process.env.TURN_SECRET;
  if (!secret) {
    throw new Error("TURN_SECRET is required when TURN_HOST is set");
  }

  // coturnのREST API認証（static-auth-secret）方式。
  // username は "有効期限(unix time):任意ラベル"、credential は
  // HMAC-SHA1(secret, username) をbase64化したもの。
  // https://github.com/coturn/coturn/blob/master/docs/turn_client_third_party_authorisation.pdf
  const expiresAt = Math.floor(Date.now() / 1000) + CREDENTIAL_TTL_SECONDS;
  const username = `${expiresAt}:${uid}`;
  const credential = createHmac("sha1", secret).update(username).digest("base64");

  return [
    publicStun,
    { urls: `stun:${host}` },
    { urls: `turn:${host}?transport=udp`, username, credential },
  ];
}
