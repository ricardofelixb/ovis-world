import type { LiveSession, MachineState } from "../ovis/world";

// The host can confirm a selection without reporting a session. Never parse a
// binding or use a transcript path as the conversation ID.
export interface RosterRow extends LiveSession {
  conversationId?: string;
}

export interface MachineRoster {
  id: string;
  name: string;
  state: MachineState;
  rows: readonly RosterRow[];
  drive?: boolean;
  observeAck?: boolean;
  speechReachable?: boolean;
  voiceConfigured?: boolean;
}

export interface AgentRecord {
  key: string;
  keyKind: "conv" | "term";
  machineId: string;
  workspaceId: string;
  paneId: string;
  terminalId: string;
  label: string;
  agentKind: string | null;
  target: LiveSession["target"];
  refusal: LiveSession["targetRefusal"];
  capabilities: { send: boolean; view: boolean; speak: boolean; dictate: boolean; seen: boolean };
  freshness: "live" | "away" | "stale";
}

export interface MachineRecord {
  id: string;
  name: string;
  state: MachineState;
}

export interface WorldModel {
  rev: number;
  agents: Record<string, AgentRecord>;
  machines: Record<string, MachineRecord>;
}

export type OvisEvent = { kind: "snapshot"; machines: readonly MachineRoster[]; at: number };

type Collection = "agents" | "machines";
type Op = { op: "put"; collection: Collection; key: string; value: AgentRecord | MachineRecord }
  | { op: "remove"; collection: Collection; key: string };
export interface Patch { baseRev: number; rev: number; ops: Op[] }

export function emptyWorld(): WorldModel {
  return { rev: 0, agents: {}, machines: {} };
}

function agentOf(machine: MachineRoster, row: RosterRow): AgentRecord {
  const { paneId, terminalId, workspaceId, session, target, targetRefusal } = row;
  const id = row.conversationId ?? (session?.kind === "id" ? session.value : undefined);
  const confirmed = id?.trim() && target?.machineId === machine.id && target.paneId === paneId
    && target.binding.trim() && !targetRefusal ? target : null;
  const keyKind = confirmed ? "conv" : "term";
  return {
    key: `${keyKind}:${machine.id}:${confirmed ? id : paneId}`, keyKind,
    machineId: machine.id, workspaceId, paneId, terminalId, agentKind: row.agent,
    label: confirmed ? row.label ?? row.agent ?? id! : "Terminal",
    target: confirmed && { machineId: machine.id, paneId, binding: confirmed.binding },
    refusal: targetRefusal && { code: targetRefusal.code, message: targetRefusal.message },
    freshness: "live",
    capabilities: {
      send: !!confirmed && !!machine.drive, view: !!machine.observeAck, seen: true,
      speak: !!machine.speechReachable, dictate: !!machine.voiceConfigured,
    },
  };
}

function changes(before: WorldModel, after: WorldModel): Patch {
  const ops: Op[] = [];
  for (const collection of ["agents", "machines"] as const) {
    for (const key of Object.keys(before[collection])) {
      if (!Object.hasOwn(after[collection], key)) ops.push({ op: "remove", collection, key });
    }
    for (const [key, value] of Object.entries(after[collection])) {
      if (value !== before[collection][key]) ops.push({ op: "put", collection, key, value });
    }
  }
  return { baseRev: before.rev, rev: after.rev, ops };
}

export function reduce(before: WorldModel, ev: OvisEvent): { model: WorldModel; patch: Patch } {
  const model = emptyWorld();
  model.rev = before.rev + 1;
  for (const machine of ev.machines) {
    const { id, name, state } = machine;
    model.machines[id] = { id, name, state };
    if (state !== "connected") continue;
    for (const row of machine.rows) {
      const agent = agentOf(machine, row);
      model.agents[agent.key] = agent;
    }
  }
  return { model, patch: changes(before, model) };
}
