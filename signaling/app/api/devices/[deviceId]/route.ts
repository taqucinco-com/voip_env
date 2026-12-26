import { NextResponse } from "next/server";
import { requireUid } from "@/lib/auth";
import { apiErrorResponse } from "@/lib/api-error";
import { registerDevice, unregisterDevice } from "@/lib/devices";

export async function PUT(request: Request, ctx: RouteContext<"/api/devices/[deviceId]">) {
  try {
    const uid = await requireUid(request);
    const { deviceId } = await ctx.params;
    await registerDevice(uid, deviceId, await request.json().catch(() => null));
    return NextResponse.json({}, { status: 200 });
  } catch (error) {
    return apiErrorResponse(error);
  }
}

export async function DELETE(request: Request, ctx: RouteContext<"/api/devices/[deviceId]">) {
  try {
    const uid = await requireUid(request);
    const { deviceId } = await ctx.params;
    await unregisterDevice(uid, deviceId);
    return NextResponse.json({}, { status: 200 });
  } catch (error) {
    return apiErrorResponse(error);
  }
}
