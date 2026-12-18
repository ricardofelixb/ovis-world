import type { OvisTransport } from "@ovis/sdk/core";
import { requestJson } from "@ovis/sdk/transport";
import type { HealthAuth } from "@ovis/protocol/access";

export async function canDrive(transport: OvisTransport, signal: AbortSignal) {
  const { auth } = await requestJson<{ auth?: HealthAuth }>(transport, "/api/health", { method: "GET", signal });
  return auth?.authenticated === true && auth.role === "drive";
}
