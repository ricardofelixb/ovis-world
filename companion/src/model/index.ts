import {
  knownStatus, seenFinishBody, seenFinishKey, shownStatusOfWord,
  type KnownStatus, type LiveSession, type MachineState, type SeenFinish,
} from "../ovis/world";
import type { ServerMessage } from "../ovis/protocol";
import { moodOf, speciesOf, type Mood, type Species } from "./species";

// The host can confirm a selection without reporting a session. Never parse a
// binding or use a transcript path as the conversation ID.
export interface RosterRow extends LiveSession {
  conversationId?: string;
  provider?: string;
  turn?: number;
  labels?: Readonly<Record<string, string>>;
  finish_id?: number;
  finish_epoch?: string;
  pendingPrompt?: boolean;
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
  species: Species;
  mood: Mood;
  attention: KnownStatus;
  finish: SeenFinish | null;
  needsYou: boolean;
  pendingPrompt: boolean;
  target: LiveSession["target"];
  refusal: LiveSession["targetRefusal"];
  capabilities: { send: boolean; view: boolean; speak: boolean; dictate: boolean; seen: boolean };
  freshness: "live" | "away" | "stale";
}

export interface MachineRecord {
  id: string;
  name: string;
  state: MachineState;
  drive: boolean;
}

export interface WorldModel {
  rev: number;
  agents: Record<string, AgentRecord>;
  machines: Record<string, MachineRecord>;
}

export type OvisEvent = { at: number } & (
  | { kind: "snapshot"; machines: readonly MachineRoster[] }
  | { kind: "prompt"; machineId: string; paneId: string; pending: boolean }
  | { kind: "seen"; finishes: readonly SeenFinish[] }
  | { kind: "frame"; machineId: string; frame: Extract<ServerMessage, { type: "pane-status" }> }
);

type Collection = "agents" | "machines";
type Op = { op: "put"; collection: Collection; key: string; value: AgentRecord | MachineRecord }
  | { op: "remove"; collection: Collection; key: string };
export interface Patch { baseRev: number; rev: number; ops: Op[] }

export function emptyWorld(): WorldModel {
  return { rev: 0, agents: {}, machines: {} };
}

function statusOf(word: string, pendingPrompt: boolean, turn?: number, labels?: RosterRow["labels"]) {
  const attention = knownStatus(shownStatusOfWord(word, turn, labels));
  return { attention, mood: moodOf(attention), pendingPrompt, needsYou: pendingPrompt || attention === "blocked" };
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
    species: speciesOf(row.agent, row.provider),
    label: confirmed ? row.label ?? row.agent ?? id! : "Terminal",
    target: confirmed && { machineId: machine.id, paneId, binding: confirmed.binding },
    refusal: targetRefusal && { code: targetRefusal.code, message: targetRefusal.message },
    ...statusOf(row.status, !!row.pendingPrompt, row.turn, row.labels),
    finish: seenFinishBody({ pc: machine.id, pane: paneId, epoch: row.finish_epoch, id: row.finish_id }),
    freshness: "live",
    capabilities: {
      send: !!confirmed && !!machine.drive && !row.pendingPrompt, view: !!machine.observeAck, seen: true,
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

function update(agent: AgentRecord, machine: MachineRecord, ev: Exclude<OvisEvent, { kind: "snapshot" }>): AgentRecord {
  if (agent.freshness !== "live") return agent;
  if (ev.kind === "seen") {
    const { finish } = agent;
    if (finish && agent.attention === "done" && ev.finishes.some(f =>
      f.id >= finish.id && seenFinishKey(f) === seenFinishKey(finish))) {
      return { ...agent, ...statusOf("idle", agent.pendingPrompt) };
    }
    return agent;
  }
  if (ev.machineId !== agent.machineId) return agent;
  if (ev.kind === "prompt") {
    if (ev.paneId !== agent.paneId) return agent;
    const send = machine.drive && !!agent.target && !ev.pending;
    return { ...agent, ...statusOf(agent.attention, ev.pending), capabilities: { ...agent.capabilities, send } };
  }
  const frame = ev.frame;
  if (frame.pane_id !== agent.paneId) return agent;
  const finish = seenFinishBody({ pc: machine.id, pane: agent.paneId, epoch: frame.finish_epoch, id: frame.finish_id });
  return { ...agent, ...statusOf(frame.agent_status, agent.pendingPrompt), finish };
}

export function reduce(before: WorldModel, ev: OvisEvent): { model: WorldModel; patch: Patch } {
  if (ev.kind !== "snapshot") {
    const model = { ...before, rev: before.rev + 1, agents: { ...before.agents } };
    for (const agent of Object.values(before.agents)) {
      model.agents[agent.key] = update(agent, before.machines[agent.machineId]!, ev);
    }
    return { model, patch: changes(before, model) };
  }
  const model = emptyWorld();
  model.rev = before.rev + 1;
  for (const machine of ev.machines) {
    const { id, name, state } = machine;
    model.machines[id] = { id, name, state, drive: !!machine.drive };
    if (state !== "connected") continue;
    for (const row of machine.rows) {
      const agent = agentOf(machine, row);
      model.agents[agent.key] = agent;
    }
  }
  return { model, patch: changes(before, model) };
}
