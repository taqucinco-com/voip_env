import { adminMessaging } from "@/lib/firebase-admin";
import { deleteDevices, findPushTargets } from "@/lib/devices";

// 呼び出しの上限（45秒）を過ぎてから届いた着信を鳴らさない。
const RINGING_TTL_MS = 45_000;

const INVALID_TOKEN_CODES = [
  "messaging/registration-token-not-registered",
  "messaging/invalid-registration-token",
];

// アプリが終了していても受け取れるよう、通知ではなくデータだけを高優先度で送る。
// 着信画面と不在着信の通知は、受け取ったアプリが表示する。
export type CallMessage =
  | { type: "incoming"; roomId: string; callerUid: string }
  // 呼び出しが終わったことを伝え、鳴っている端末を止める。
  | { type: "stop"; roomId: string; callerUid: string; reason: string };

// 相手がアプリを開いていればRealtime Database経由でも着信に気づけるため、
// 送信に失敗しても通話の処理は続ける。
export async function sendCallMessage(uid: string, message: CallMessage): Promise<void> {
  try {
    const targets = await findPushTargets(uid);
    if (targets.length === 0) {
      return;
    }
    const { responses } = await adminMessaging().sendEachForMulticast({
      tokens: targets.map(({ token }) => token),
      data: message,
      android: { priority: "high", ttl: RINGING_TTL_MS },
    });

    const invalidDeviceIds = targets
      .filter((_, index) => INVALID_TOKEN_CODES.includes(responses[index].error?.code ?? ""))
      .map(({ deviceId }) => deviceId);
    if (invalidDeviceIds.length > 0) {
      await deleteDevices(invalidDeviceIds);
    }
    const errorCodes = responses.flatMap(({ error }) => (error ? [error.code] : []));
    console.log(
      `sent ${message.type} to ${responses.length - errorCodes.length}/${responses.length} devices` +
        (errorCodes.length > 0 ? ` (${errorCodes.join(", ")})` : ""),
    );
  } catch (error) {
    console.error(`failed to send ${message.type}`, error);
  }
}
