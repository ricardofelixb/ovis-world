import { syntheticWorkspace } from "@ovis/hc/snapshot";
import type { AgentKind } from "@ovis/protocol/agents";
import { MAX_LABEL_CHARS } from "@ovis/protocol/labels";
import { drivenHere, machinePath, type Machine, type MachineRoster } from "@ovis/protocol/machines";
import { SUPPORTED_AGENT_KINDS } from "@ovis/protocol/supported-agents";
import { createNativeClient, isOvisError, type OvisTransport } from "@ovis/sdk/core";
import { requestJson } from "@ovis/sdk/transport";
import type { WorldModel } from "../model";
import { canDrive } from "./send";

export function hireId(value: unknown): value is string {
  return typeof value === "string" && /^[A-Za-z0-9_.:-]{1,128}$/.test(value);
}

function displayName(value: string, fallback: string, workspaceId?: string) {
  const name = typeof value === "string" ? Bun.stripANSI(value).replace(/\p{Cf}/gu, "").replace(/[\s\p{Cc}]+/gu, " ").trim() : "";
  const bounded = name.slice(0, MAX_LABEL_CHARS).replace(/\p{Cs}/gu, "").trimEnd();
  return bounded && bounded !== workspaceId && name !== workspaceId && !/[/\\]/.test(name) ? bounded : fallback;
}

function live(world: WorldModel, id: string) {
  const pc = world.machines[id];
  return !world.needsSnapshot && pc?.freshness === "live" && pc.state === "connected" && pc.drive;
}

async function choices(transport: OvisTransport, machine: Machine, signal: AbortSignal) {
  const { id } = machine;
  const client = createNativeClient({ transport }, id);
  const [rows, { agents }] = await Promise.all([
    client.workspaces.list({ passive: true, signal }),
    requestJson<{ agents: AgentKind[] }>(transport, machinePath(id, "agents"), { method: "GET", signal }),
  ]);
  return {
    id, name: displayName(machine.name, "Machine"),
    workspaces: rows.filter(w => hireId(w.workspace_id) && !syntheticWorkspace(w.workspace_id))
      .map(({ workspace_id, label, number }, i) => ({ id: workspace_id,
        name: displayName(label, `Workspace ${Number.isSafeInteger(number) && number > 0 ? number : i + 1}`, workspace_id) })),
    // Match the pinned host-panes.fetchAgentKinds, including older bridges.
    agents: agents.filter(a => SUPPORTED_AGENT_KINDS.has(a.kind) && a.installed !== false)
      .map(({ kind, label }) => ({ kind, label: displayName(label, kind) })),
  };
}

export async function hireCatalog(transport: OvisTransport, world: () => WorldModel, signal: AbortSignal) {
  try {
    if (!await canDrive(transport, signal)) return { machines: [], error: "denied" };
    const { machines } = await requestJson<MachineRoster>(transport, "/api/machines", { method: "GET", signal });
    const eligible = machines.filter(m => m.enabled && m.state === "connected" && drivenHere(m) && live(world(), m.id));
    const results = await Promise.all(eligible.map(m => choices(transport, m, signal).catch(() => null)));
    return { machines: results.filter(m => m !== null && live(world(), m.id)) };
  } catch (error) {
    const denied = isOvisError(error) && (error.kind === "unauthorized" || error.kind === "forbidden");
    return { machines: [], error: denied ? "denied" : "unavailable" };
  }
}
