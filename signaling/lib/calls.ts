import { ServerValue } from "firebase-admin/database";
import { adminDb } from "@/lib/firebase-admin";
import { ApiError } from "@/lib/api-error";
import { sendCallMessage } from "@/lib/push";
import { buildIceServers, type IceServer } from "@/lib/turn-credentials";

type CallStatus = "calling" | "active" | "ended";
// voip: 応答後のSDPとICE candidateの交換を、双方のアプリが自動で行う。
// manual: 動作確認のため、画面のボタンで行う。
export const CALL_MODES = ["voip", "manual"] as const;
export type CallMode = (typeof CALL_MODES)[number];
type EndReason = "rejected" | "cancelled" | "hangup" | "disconnected";

type CallRecord = {
  groupId: string;
  caller: string;
  callee: string;
  mode: CallMode;
  status: CallStatus;
  endedReason: EndReason | null;
  endedBy: string | null;
  createdAt: number | object;
  answeredAt: number | object | null;
  endedAt: number | object | null;
  // 参加者の接続が切れた時刻。クライアントがonDisconnect()で予約し、再接続すると消す。
  disconnectedAt?: Record<string, number>;
  // 通話を保留にしている参加者。
  heldBy?: Record<string, true>;
};

export async function startCall(
  callerUid: string,
  calleeUid: string,
  groupId: string,
  mode: CallMode,
): Promise<{ roomId: string; iceServers: IceServer[] }> {
  if (callerUid === calleeUid) {
    throw new ApiError(400, "INVALID_REQUEST", "callerUid must differ from the authenticated user");
  }

  const membersSnapshot = await adminDb().ref(`groups/${groupId}/members`).get();
  const members = (membersSnapshot.val() ?? {}) as Record<string, boolean>;
  if (!members[callerUid] || !members[calleeUid]) {
    throw new ApiError(403, "NOT_GROUP_MEMBER", "caller and callee must both belong to the group");
  }

  // Realtime Databaseのtransaction()は単一refにしか効かないため、
  // caller/calleeそれぞれのstatusを個別にtransactionで押さえる。
  // calleeが busy だった場合は、先に busy にしたcallerを online へ補償する。
  const callerStatusRef = adminDb().ref(`users/${callerUid}/status`);
  const calleeStatusRef = adminDb().ref(`users/${calleeUid}/status`);

  const callerResult = await callerStatusRef.transaction((current) =>
    current === "busy" ? undefined : "busy",
  );
  if (!callerResult.committed) {
    throw new ApiError(409, "CALLER_BUSY", "caller is already in a call");
  }

  const calleeResult = await calleeStatusRef.transaction((current) =>
    current === "busy" ? undefined : "busy",
  );
  if (!calleeResult.committed) {
    await callerStatusRef.set("online");
    throw new ApiError(409, "CALLEE_BUSY", "callee is already in a call");
  }

  const roomRef = adminDb().ref("calls").push();
  const roomId = roomRef.key;
  if (!roomId) {
    throw new Error("failed to allocate roomId");
  }

  const call: CallRecord = {
    groupId,
    caller: callerUid,
    callee: calleeUid,
    mode,
    status: "calling",
    endedReason: null,
    endedBy: null,
    createdAt: ServerValue.TIMESTAMP,
    answeredAt: null,
    endedAt: null,
  };

  await adminDb().ref().update({
    [`calls/${roomId}`]: call,
    [`users/${calleeUid}/incomingCall`]: {
      roomId,
      callerUid,
      groupId,
      createdAt: ServerValue.TIMESTAMP,
    },
  });

  if (mode === "voip") {
    // Cloud Runはレスポンスを返した後の処理を保証しないため、送信の完了を待つ。
    await sendCallMessage(calleeUid, { type: "incoming", roomId, callerUid });
  }

  return { roomId, iceServers: buildIceServers(callerUid) };
}

// 着信者のすべての端末を鳴り止ませる。
async function stopRinging(roomId: string, call: CallRecord, reason: string): Promise<void> {
  if (call.mode === "voip") {
    await sendCallMessage(call.callee, { type: "stop", roomId, callerUid: call.caller, reason });
  }
}

async function getCallOrThrow(roomId: string): Promise<CallRecord> {
  const snapshot = await adminDb().ref(`calls/${roomId}`).get();
  const call = snapshot.val() as CallRecord | null;
  if (!call) {
    throw new ApiError(404, "CALL_NOT_FOUND", `call ${roomId} does not exist`);
  }
  return call;
}

export async function acceptCall(
  uid: string,
  roomId: string,
): Promise<{ iceServers: IceServer[] }> {
  const call = await getCallOrThrow(roomId);
  if (call.callee !== uid) {
    throw new ApiError(403, "NOT_CALL_PARTICIPANT", "only the callee can accept a call");
  }
  // getCallOrThrow()で取得済みの実際の値を使って、transaction()を試みる前にfail-fastする。
  if (call.status !== "calling") {
    throw new ApiError(409, "INVALID_CALL_STATE", `cannot accept a call in status "${call.status}"`);
  }

  // call.statusの事前確認は済んでいるが、ここのcurrentはSDKのローカルキャッシュ由来で、
  // pathが未キャッシュだとnullになりうる（getCallOrThrow()のget()では温まらない）。
  // nullもcalling同様に許容し、実際のサーバー値との食い違いはtransaction()のリトライに委ねる。
  const statusRef = adminDb().ref(`calls/${roomId}/status`);
  const result = await statusRef.transaction((current) =>
    current === null || current === "calling" ? "active" : undefined,
  );
  if (!result.committed) {
    throw new ApiError(409, "INVALID_CALL_STATE", `cannot accept a call in status "${call.status}"`);
  }

  await adminDb().ref().update({
    [`calls/${roomId}/answeredAt`]: ServerValue.TIMESTAMP,
    [`users/${uid}/incomingCall`]: null,
  });
  await stopRinging(roomId, call, "answered");

  return { iceServers: buildIceServers(uid) };
}

function endReasonByOperation(call: CallRecord, uid: string): EndReason {
  if (call.status !== "calling") {
    return "hangup";
  }
  return uid === call.callee ? "rejected" : "cancelled";
}

// onlyWhileCalling: 呼び出し中の場合だけ終了する。着信画面からの拒否は遅れて届くことがあり、
// その間に別の端末で応答した通話を切ってしまわないようにする。
export async function endCall(
  uid: string,
  roomId: string,
  { onlyWhileCalling = false }: { onlyWhileCalling?: boolean } = {},
): Promise<{ status: CallStatus; reason: EndReason | null }> {
  const call = await getCallOrThrow(roomId);
  if (call.caller !== uid && call.callee !== uid) {
    throw new ApiError(403, "NOT_CALL_PARTICIPANT", "uid is not a participant of this call");
  }

  if (call.status === "ended") {
    return { status: "ended", reason: call.endedReason ?? "hangup" };
  }

  if (onlyWhileCalling && call.status !== "calling") {
    return { status: call.status, reason: null };
  }

  const peerUid = uid === call.caller ? call.callee : call.caller;
  const reason = call.disconnectedAt?.[peerUid] ? "disconnected" : endReasonByOperation(call, uid);

  const statusRef = adminDb().ref(`calls/${roomId}/status`);
  const result = await statusRef.transaction((current) =>
    current === "ended" || (onlyWhileCalling && current === "active") ? undefined : "ended",
  );

  if (!result.committed) {
    // 別リクエストが先に状態を変えたレース: 現在値を読み直して冪等に返す
    const latest = await getCallOrThrow(roomId);
    return { status: latest.status, reason: latest.endedReason ?? null };
  }

  await adminDb().ref().update({
    [`calls/${roomId}/endedReason`]: reason,
    [`calls/${roomId}/endedBy`]: uid,
    [`calls/${roomId}/endedAt`]: ServerValue.TIMESTAMP,
    [`users/${call.caller}/status`]: "online",
    [`users/${call.callee}/status`]: "online",
    [`users/${call.callee}/incomingCall`]: null,
  });
  if (call.status === "calling") {
    await stopRinging(roomId, call, reason);
  }

  return { status: "ended", reason };
}

// 保留にするかどうかは端末のOSが決め、相手にはその状態だけを伝える。
export async function setOnHold(uid: string, roomId: string, isOnHold: boolean): Promise<void> {
  const call = await getCallOrThrow(roomId);
  if (call.caller !== uid && call.callee !== uid) {
    throw new ApiError(403, "NOT_CALL_PARTICIPANT", "uid is not a participant of this call");
  }
  if (call.status !== "active") {
    throw new ApiError(409, "INVALID_CALL_STATE", `cannot hold a call in status "${call.status}"`);
  }

  await adminDb().ref(`calls/${roomId}/heldBy/${uid}`).set(isOnHold ? true : null);
}

export async function submitOffer(uid: string, roomId: string, sdp: string): Promise<void> {
  const call = await getCallOrThrow(roomId);
  if (call.caller !== uid) {
    throw new ApiError(403, "NOT_CALL_PARTICIPANT", "only the caller can submit an offer");
  }

  await adminDb().ref(`calls/${roomId}/offer`).set({
    sdp,
    createdAt: ServerValue.TIMESTAMP,
  });
}

export async function submitAnswer(uid: string, roomId: string, sdp: string): Promise<void> {
  const call = await getCallOrThrow(roomId);
  if (call.callee !== uid) {
    throw new ApiError(403, "NOT_CALL_PARTICIPANT", "only the callee can submit an answer");
  }

  await adminDb().ref(`calls/${roomId}/answer`).set({
    sdp,
    createdAt: ServerValue.TIMESTAMP,
  });
}

export type IceCandidateInput = {
  candidate: string;
  sdpMid: string | null;
  sdpMLineIndex: number | null;
};

export async function submitIceCandidate(
  uid: string,
  roomId: string,
  candidate: IceCandidateInput,
): Promise<void> {
  const call = await getCallOrThrow(roomId);
  if (call.caller !== uid && call.callee !== uid) {
    throw new ApiError(403, "NOT_CALL_PARTICIPANT", "uid is not a participant of this call");
  }

  const side = uid === call.caller ? "caller" : "callee";
  await adminDb().ref(`calls/${roomId}/iceCandidates/${side}`).push({
    ...candidate,
    createdAt: ServerValue.TIMESTAMP,
  });
}
