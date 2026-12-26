import { NextResponse } from "next/server";
import { requireUid } from "@/lib/auth";
import { endCall } from "@/lib/calls";
import { apiErrorResponse } from "@/lib/api-error";

export async function POST(
  request: Request,
  ctx: RouteContext<"/api/calls/[roomId]/end">,
) {
  try {
    const uid = await requireUid(request);
    const { roomId } = await ctx.params;

    const body = await request.json().catch(() => null);
    const result = await endCall(uid, roomId, {
      onlyWhileCalling: body?.onlyWhileCalling === true,
    });
    return NextResponse.json(result, { status: 200 });
  } catch (error) {
    return apiErrorResponse(error);
  }
}
