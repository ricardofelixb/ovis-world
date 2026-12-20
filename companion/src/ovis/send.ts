import type { OvisTransport } from "@ovis/sdk/core";
import { requestJson, sendJson } from "@ovis/sdk/transport";
import { attachment } from "@ovis/sdk/resource-requests";
import { machinePath } from "./protocol";
import type { HealthAuth } from "@ovis/protocol/access";

export async function uploadPaneImage(transport: OvisTransport, machineId: string, paneId: string, png: Uint8Array, signal: AbortSignal) {
  const body = attachment(paneId, Buffer.from(png).toString("base64"), "image/png");
  const result = await sendJson<{ path: string }>(transport, "POST", machinePath(machineId, "pane/image"), body, signal);
  if (typeof result?.path !== "string" || !result.path.trim()) throw Error("Missing image path");
  return result;
}

export async function canDrive(transport: OvisTransport, signal: AbortSignal) {
  const { auth } = await requestJson<{ auth?: HealthAuth }>(transport, "/api/health", { method: "GET", signal });
  return auth?.authenticated === true && auth.role === "drive";
}
