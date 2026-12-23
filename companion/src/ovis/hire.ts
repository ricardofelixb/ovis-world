import { syntheticWorkspace } from "./extensions/fork";
import type { AgentKind } from "@ovis/protocol/agents";
import type { DirectoryListing } from "@ovis/protocol/directories";
import { MAX_LABEL_CHARS } from "@ovis/protocol/labels";
import { firstMessageFault, hasNoControlCharacters } from "@ovis/protocol/launch-rules";
import type { TabCreated } from "@ovis/protocol/workspace-lifecycle";
import { drivenHere, machinePath, type Machine, type MachineRoster } from "@ovis/protocol/machines";
import { SUPPORTED_AGENT_KINDS } from "@ovis/protocol/supported-agents";
import { createNativeClient, isOvisError, type OvisTransport } from "@ovis/sdk/core";
import { requestJson } from "@ovis/sdk/transport";
import type { WorldModel } from "../model";
import { canDrive } from "./send";

export function hireId(value: unknown): value is string {
  return typeof value === "string" && /^[A-Za-z0-9_.:-]{1,128}$/.test(value);
}

export function displayName(value: string, fallback: string, workspaceId?: string) {
  const name = typeof value === "string" ? Bun.stripANSI(value).replace(/\p{Cf}/gu, "").replace(/[\s\p{Cc}]+/gu, " ").trim() : "";
  const bounded = name.slice(0, MAX_LABEL_CHARS).replace(/\p{Cs}/gu, "").trimEnd();
  return bounded && bounded !== workspaceId && name !== workspaceId && !/[/\\]/.test(name) ? bounded : fallback;
}

function live(world: WorldModel, id: string) {
  const pc = world.machines[id];
  // Discovery can join with drive unset on rowless machines. Use the mirror
  // for liveness and fresh canDrive + drivenHere for permission.
  return !world.needsSnapshot && pc?.freshness === "live" && pc.state === "connected";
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

export type HireMachine = Awaited<ReturnType<typeof choices>>;
export type Selection = { machine_id: string; workspace_id: string; kind: string; first_message?: string };
export type DirectoryQuery = { machine_id: string; path?: string };
export type WorkspaceSelection = { machine_id: string; cwd: string; label?: string; kind: string; first_message?: string };

const MAX_PATH_CHARS = 4096;

function validPath(value: unknown, allowEmpty = false): value is string {
  return typeof value === "string" && value.length <= MAX_PATH_CHARS && hasNoControlCharacters(value) &&
    (allowEmpty || value.trim().length > 0);
}

function validLabel(value: unknown): boolean {
  return value === undefined || (typeof value === "string" && value.trim().length > 0 &&
    value.length <= MAX_LABEL_CHARS && hasNoControlCharacters(value));
}

function emptyDirs(error: "denied" | "unavailable" | "not_found") {
  return { path: "", parent: null as string | null, home: "", directories: [] as string[], truncated: false, error };
}

async function driveMachines(transport: OvisTransport, world: () => WorldModel, signal: AbortSignal) {
  try {
    if (!await canDrive(transport, signal)) return { machines: [], error: "denied" };
    const { machines } = await requestJson<MachineRoster>(transport, "/api/machines", { method: "GET", signal });
    return { machines: machines.filter(m => m.enabled && m.state === "connected" && drivenHere(m) && live(world(), m.id)) };
  } catch (error) {
    const denied = isOvisError(error) && (error.kind === "unauthorized" || error.kind === "forbidden");
    return { machines: [], error: denied ? "denied" : "unavailable" };
  }
}

export async function hireCatalog(transport: OvisTransport, world: () => WorldModel, signal: AbortSignal, target?: string) {
  const roster = await driveMachines(transport, world, signal);
  const eligible = roster.machines.filter(m => !target || m.id === target);
  const results = await Promise.all(eligible.map(m => choices(transport, m, signal).catch(() => null)));
  const machines = results.filter((m): m is HireMachine => m !== null && live(world(), m.id));
  if (!machines.length && results.length) return { machines, error: "unavailable" };
  return { machines, error: roster.error };
}

function messageState(message: TabCreated["first_message"]) {
  if (!message || typeof message !== "object") return "unknown";
  if ("error" in message) return message.error ? "failed" : "unknown";
  if (typeof message.id !== "string" || !message.id) return "unknown";
  if (message.held === undefined) return "queued";
  return typeof message.held === "string" && message.held ? "held" : "unknown";
}

function createError(error: unknown, unknown: { status: string; message_state?: string }) {
  if (isOvisError(error)) {
    if (error.kind === "forbidden" || error.kind === "unauthorized") return { status: "denied" };
    if (["not_found", "usage", "conflict", "busy", "writes_held", "unsupported"].includes(error.kind)) return { status: "unavailable" };
  }
  return unknown;
}

export async function hireDirectories(transport: OvisTransport, world: () => WorldModel, signal: AbortSignal,
  offered: HireMachine[], { machine_id, path }: DirectoryQuery) {
  if (!hireId(machine_id) || (path !== undefined && !validPath(path, true))) return emptyDirs("denied");
  const selected = offered.find(m => m.id === machine_id);
  if (!selected || !live(world(), machine_id)) return emptyDirs("unavailable");

  const roster = await driveMachines(transport, world, signal);
  if (signal.aborted || !roster.machines.some(m => m.id === machine_id && displayName(m.name, "Machine") === selected.name)) {
    return emptyDirs(roster.error === "denied" ? "denied" : "unavailable");
  }

  try {
    const query = new URLSearchParams({ path: path ?? "" });
    const listing = await requestJson<DirectoryListing>(
      transport,
      machinePath(machine_id, `workspace/directories?${query.toString()}`),
      { method: "GET", signal },
    );
    if (!live(world(), machine_id) || !listing || typeof listing !== "object" ||
        !validPath(listing.path, false) || (listing.parent !== null && !validPath(listing.parent, false)) ||
        !validPath(listing.home, true) || !Array.isArray(listing.directories) || typeof listing.truncated !== "boolean") {
      return emptyDirs("unavailable");
    }
    const directories = listing.directories.filter((d): d is string =>
      typeof d === "string" && d.length >= 1 && d.length <= 255 && hasNoControlCharacters(d) && !/[/\\]/.test(d));
    return { path: listing.path, parent: listing.parent, home: listing.home, directories, truncated: listing.truncated };
  } catch (error) {
    if (isOvisError(error)) {
      if (error.kind === "unauthorized" || error.kind === "forbidden") return emptyDirs("denied");
      if (error.kind === "not_found" || error.kind === "usage") return emptyDirs("not_found");
    }
    return emptyDirs("unavailable");
  }
}

export async function createHire(transport: OvisTransport, world: () => WorldModel, signal: AbortSignal,
  offered: HireMachine[], { machine_id, workspace_id, kind, first_message }: Selection) {
  if (!hireId(machine_id) || !hireId(workspace_id) || !hireId(kind) || first_message === null || firstMessageFault(first_message, true)) {
    return { status: "denied" };
  }
  const selected = offered.find(m => m.id === machine_id);
  const workspace = selected?.workspaces.find(w => w.id === workspace_id);
  const agent = selected?.agents.find(a => a.kind === kind);
  if (!selected || !workspace || !agent || !live(world(), machine_id)) return { status: "unavailable" };

  const catalog = await hireCatalog(transport, world, signal, machine_id);
  const current = catalog.machines[0];
  if (!current || current.name !== selected.name ||
      !current.workspaces.some(w => w.id === workspace_id && w.name === workspace.name) ||
      !current.agents.some(a => a.kind === kind && a.label === agent.label)) return { status: catalog.error ?? "unavailable" };
  // Remote reads can outlast a change of role or a machine disconnect.
  const roster = await driveMachines(transport, world, signal);
  if (signal.aborted || !roster.machines.some(m => m.id === machine_id && displayName(m.name, "Machine") === selected.name)) {
    return { status: roster.error ?? "unavailable" };
  }

  // From dispatch onward a lost reply may mean a surviving tab. Never retry.
  const unknown = { status: "unknown", ...(first_message && { message_state: "unknown" }) };
  try {
    const client = createNativeClient({ transport }, machine_id);
    const tab = await client.workspaces.createTab(workspace_id, { agent: { kind }, ...(first_message && { first_message }), signal });
    if (tab.workspace_id !== workspace_id || !hireId(tab.pane_id) || typeof tab.agent_started !== "boolean") return unknown;
    return { status: tab.agent_started ? "started" : "failed", machine_id, workspace_id, kind, pane_id: tab.pane_id,
      ...(first_message && { message_state: tab.agent_started ? messageState(tab.first_message) : "failed" }) };
  } catch (error) {
    return createError(error, unknown);
  }
}

export async function createWorkspaceHire(transport: OvisTransport, world: () => WorldModel, signal: AbortSignal,
  offered: HireMachine[], { machine_id, cwd, label, kind, first_message }: WorkspaceSelection) {
  if (!hireId(machine_id) || !validPath(cwd, false) || !validLabel(label) || !hireId(kind) ||
      first_message === null || firstMessageFault(first_message, true)) {
    return { status: "denied" };
  }
  const selected = offered.find(m => m.id === machine_id);
  const agent = selected?.agents.find(a => a.kind === kind);
  if (!selected || !agent || !live(world(), machine_id)) return { status: "unavailable" };

  const catalog = await hireCatalog(transport, world, signal, machine_id);
  const current = catalog.machines[0];
  if (!current || current.name !== selected.name ||
      !current.agents.some(a => a.kind === kind && a.label === agent.label)) return { status: catalog.error ?? "unavailable" };
  // Remote reads can outlast a change of role or a machine disconnect.
  const roster = await driveMachines(transport, world, signal);
  if (signal.aborted || !roster.machines.some(m => m.id === machine_id && displayName(m.name, "Machine") === selected.name)) {
    return { status: roster.error ?? "unavailable" };
  }

  // From dispatch onward a lost reply may mean a surviving workspace. Never retry.
  const unknown = { status: "unknown", ...(first_message && { message_state: "unknown" }) };
  try {
    const client = createNativeClient({ transport }, machine_id);
    const created = await client.workspaces.create({
      cwd,
      ...(label !== undefined && { label }),
      agent: { kind },
      ...(first_message && { first_message }),
      signal,
    });
    if (!hireId(created.workspace_id) || syntheticWorkspace(created.workspace_id) ||
        !hireId(created.pane_id) || typeof created.agent_started !== "boolean") return unknown;
    return {
      status: created.agent_started ? "started" : "failed",
      machine_id,
      workspace_id: created.workspace_id,
      kind,
      pane_id: created.pane_id,
      ...(first_message && { message_state: created.agent_started ? messageState(created.first_message) : "failed" }),
    };
  } catch (error) {
    return createError(error, unknown);
  }
}
