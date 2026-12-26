import type { Database } from "firebase-admin/database";

// 終了直後は、相手のクライアントがendedReasonを読み取れるように残しておく。
const RETENTION_MS = 60 * 60 * 1000;
const BATCH_SIZE = 200;

// 終了から一定時間たったcalls/{roomId}を削除し、削除した件数を返す。
// endedAtは終了時にだけ書き込まれるため、通話中や呼び出し中の記録は対象にならない。
// startAt(1)を指定するのは、endedAtがない記録がendAt()だけでは結果に含まれるため。
// https://firebase.google.com/docs/database/admin/retrieve-data#orderbychild
export async function deleteEndedCalls(db: Database, now = Date.now()): Promise<number> {
  const callsRef = db.ref("calls");
  const expiredCalls = callsRef
    .orderByChild("endedAt")
    .startAt(1)
    .endAt(now - RETENTION_MS)
    .limitToFirst(BATCH_SIZE);

  let deletedCount = 0;
  while (true) {
    const snapshot = await expiredCalls.get();
    const roomIds = Object.keys(snapshot.val() ?? {});
    if (roomIds.length === 0) {
      return deletedCount;
    }
    await callsRef.update(Object.fromEntries(roomIds.map((roomId) => [roomId, null])));
    deletedCount += roomIds.length;
  }
}
