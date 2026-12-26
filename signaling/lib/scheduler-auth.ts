import { OAuth2Client } from "google-auth-library";
import { ApiError } from "@/lib/api-error";

// Makefileのschedule-cleanupが、Cloud Schedulerのジョブに同じ値を設定する。
const AUDIENCE = "signaling-cleanup";

const client = new OAuth2Client();

// Cloud Schedulerが付けるOIDCトークンを検証し、専用のサービスアカウント以外の呼び出しを拒否する。
// サービスはモバイルアプリ向けに公開しており、Cloud Run側では呼び出し元を確認しないため。
// https://cloud.google.com/scheduler/docs/http-target-auth
export async function requireScheduler(request: Request): Promise<void> {
  const invoker = process.env.CLEANUP_INVOKER;
  const match = (request.headers.get("authorization") ?? "").match(/^Bearer (.+)$/);
  if (!invoker || !match) {
    throw new ApiError(401, "UNAUTHENTICATED", "only the scheduler can call this endpoint");
  }

  const payload = await client
    .verifyIdToken({ idToken: match[1], audience: AUDIENCE })
    .then((ticket) => ticket.getPayload())
    .catch(() => undefined);
  if (!payload?.email_verified || payload.email !== invoker) {
    throw new ApiError(401, "UNAUTHENTICATED", "only the scheduler can call this endpoint");
  }
}
