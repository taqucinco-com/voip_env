import { NextResponse } from "next/server";
import { requireUid } from "@/lib/auth";
import { CALL_MODES, startCall, type CallMode } from "@/lib/calls";
import { ApiError, apiErrorResponse } from "@/lib/api-error";

export async function POST(request: Request) {
  try {
    const callerUid = await requireUid(request);

    const body = await request.json().catch(() => null);
    const calleeUid = body?.calleeUid;
    const groupId = body?.groupId;
    const mode = body?.mode ?? "manual";
    if (typeof calleeUid !== "string" || typeof groupId !== "string") {
      throw new ApiError(400, "INVALID_REQUEST", "calleeUid and groupId are required strings");
    }
    if (!CALL_MODES.includes(mode)) {
      throw new ApiError(400, "INVALID_REQUEST", `mode must be one of: ${CALL_MODES.join(", ")}`);
    }

    const result = await startCall(callerUid, calleeUid, groupId, mode as CallMode);
    return NextResponse.json(result, { status: 201 });
  } catch (error) {
    return apiErrorResponse(error);
  }
}
