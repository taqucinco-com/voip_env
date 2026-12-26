import { NextResponse } from "next/server";
import { requireUid } from "@/lib/auth";
import { setOnHold } from "@/lib/calls";
import { ApiError, apiErrorResponse } from "@/lib/api-error";

export async function POST(
  request: Request,
  ctx: RouteContext<"/api/calls/[roomId]/hold">,
) {
  try {
    const uid = await requireUid(request);
    const { roomId } = await ctx.params;

    const body = await request.json().catch(() => null);
    const isOnHold = body?.isOnHold;
    if (typeof isOnHold !== "boolean") {
      throw new ApiError(400, "INVALID_REQUEST", "isOnHold is a required boolean");
    }

    await setOnHold(uid, roomId, isOnHold);
    return NextResponse.json({}, { status: 200 });
  } catch (error) {
    return apiErrorResponse(error);
  }
}
