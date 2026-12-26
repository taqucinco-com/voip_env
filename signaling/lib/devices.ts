import { ServerValue } from "firebase-admin/database";
import { ApiError } from "@/lib/api-error";
import { adminDb } from "@/lib/firebase-admin";

const PLATFORMS = ["android"] as const;
// アプリがFirebaseのインストールIDを渡す。Realtime Databaseのキーに使えない文字を含まないことを確かめる。
const DEVICE_ID_PATTERN = /^[A-Za-z0-9_-]{16,64}$/;
const MAX_TOKEN_LENGTH = 4096;

type Device = {
  uid: string;
  token: string;
  platform: (typeof PLATFORMS)[number];
  updatedAt: number | object;
};

export type PushTarget = { deviceId: string; token: string };

function deviceRef(deviceId: string) {
  if (!DEVICE_ID_PATTERN.test(deviceId)) {
    throw new ApiError(400, "INVALID_REQUEST", "deviceId is malformed");
  }
  return adminDb().ref(`devices/${deviceId}`);
}

// 端末ごとに1件とし、持ち主を1人に限る。別のアカウントでログインすると持ち主が入れ替わり、
// 前の利用者への着信がその端末で鳴らなくなる。
export async function registerDevice(
  uid: string,
  deviceId: string,
  body: { token?: unknown; platform?: unknown } | null,
): Promise<void> {
  const { token, platform } = body ?? {};
  if (typeof token !== "string" || token.length === 0 || token.length > MAX_TOKEN_LENGTH) {
    throw new ApiError(400, "INVALID_REQUEST", "token is a required string");
  }
  const knownPlatform = PLATFORMS.find((candidate) => candidate === platform);
  if (!knownPlatform) {
    throw new ApiError(400, "INVALID_REQUEST", `platform must be one of: ${PLATFORMS.join(", ")}`);
  }
  const device: Device = {
    uid,
    token,
    platform: knownPlatform,
    updatedAt: ServerValue.TIMESTAMP,
  };
  await deviceRef(deviceId).set(device);
}

// すでに別の利用者の端末になっている場合は、その登録を消さない。
export async function unregisterDevice(uid: string, deviceId: string): Promise<void> {
  await deviceRef(deviceId).transaction((current: Device | null) =>
    current && current.uid !== uid ? undefined : null,
  );
}

export async function findPushTargets(uid: string): Promise<PushTarget[]> {
  const snapshot = await adminDb().ref("devices").orderByChild("uid").equalTo(uid).get();
  const devices = (snapshot.val() ?? {}) as Record<string, Device>;
  return Object.entries(devices).map(([deviceId, { token }]) => ({ deviceId, token }));
}

export async function deleteDevices(deviceIds: string[]): Promise<void> {
  await adminDb()
    .ref("devices")
    .update(Object.fromEntries(deviceIds.map((deviceId) => [deviceId, null])));
}
