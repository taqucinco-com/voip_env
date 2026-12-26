import { NextResponse } from "next/server";
import { apiErrorResponse } from "@/lib/api-error";
import { deleteEndedCalls } from "@/lib/delete-ended-calls";
import { adminDb } from "@/lib/firebase-admin";
import { requireScheduler } from "@/lib/scheduler-auth";

// Cloud Schedulerから定期的に呼び出される。
export async function POST(request: Request) {
  try {
    await requireScheduler(request);
    const deletedCount = await deleteEndedCalls(adminDb());
    console.log(`deleted ${deletedCount} ended calls`);
    return NextResponse.json({ deletedCount });
  } catch (error) {
    return apiErrorResponse(error);
  }
}
