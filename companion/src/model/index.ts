import {
  knownStatus, rollupStatus, seenFinishBody, seenFinishKey, shownStatusOfWord,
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
  parent_pane_id?: string;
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
  parentKey: string | null;
  helpers: string[];
  target: LiveSession["target"];
  refusal: LiveSession["targetRefusal"];
  capabilities: { send: boolean; view: boolean; speak: boolean; dictate: boolean; seen: boolean };
  freshness: "live" | "away" | "stale";
  awayUntil?: number;
}

export interface MachineRecord {
  id: string;
  name: string;
  state: MachineState;
  drive: boolean;
  freshness: "live" | "stale";
  attention: KnownStatus;
  workspaces: Record<string, KnownStatus>;
}

export interface WorldModel {
  rev: number;
  needsSnapshot: boolean;
  agents: Record<string, AgentRecord>;
  machines: Record<string, MachineRecord>;
}

// at is elapsed milliseconds, supplied by the caller so expiry replays exactly.
// Only a full snapshot can start a new stream after a gap or a drop.
export type OvisEvent = { at: number; baseRev?: number } & (
  | { kind: "tick" }
  | { kind: "drop" }
  | { kind: "missed"; dropped: number }
  | { kind: "snapshot"; machines: readonly MachineRoster[] }
  | { kind: "roster"; machine: MachineRoster }
  | { kind: "prompt"; machineId: string; paneId: string; pending: boolean }
  | { kind: "seen"; finishes: readonly SeenFinish[] }
  | { kind: "frame"; machineId: string; frame: Extract<ServerMessage, { type: "pane-status" }> }
);

type Collection = "agents" | "machines";
type Op = { op: "put"; collection: Collection; key: string; value: AgentRecord | MachineRecord }
  | { op: "remove"; collection: Collection; key: string };
export interface Patch { baseRev: number; rev: number; needsSnapshot: boolean; ops: Op[] }

export function emptyWorld(): WorldModel {
  return { rev: 0, needsSnapshot: false, agents: {}, machines: {} };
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
    freshness: "live", parentKey: null, helpers: [],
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
  return { baseRev: before.rev, rev: after.rev, needsSnapshot: after.needsSnapshot, ops };
}

function rollup(model: WorldModel, id: string) {
  const live = Object.values(model.agents).filter(a => a.machineId === id && a.freshness === "live");
  const groups = Map.groupBy(live, a => a.workspaceId);
  const status = (agents: AgentRecord[]) => rollupStatus(agents.map(a => a.attention));
  const workspaces = Object.fromEntries(Array.from(groups, ([key, agents]) => [key, status(agents)]));
  model.machines[id] = { ...model.machines[id]!, attention: status(live), workspaces };
}

function unavailable(agent: AgentRecord, awayAt?: number): AgentRecord {
  return {
    ...agent, target: null, parentKey: null, helpers: [], needsYou: false, pendingPrompt: false,
    ...awayAt === undefined ? { freshness: "stale" as const }
      : { freshness: "away" as const, awayUntil: awayAt + 5 * 60_000 },
    capabilities: { send: false, view: false, speak: false, dictate: false, seen: false },
  };
}

function replaceRoster(model: WorldModel, machine: MachineRoster, at: number) {
  const { id, name, state } = machine;
  const online = state === "connected";
  model.machines[id] = {
    id, name, state, drive: online && !!machine.drive, freshness: online ? "live" : "stale",
    attention: "unknown", workspaces: {},
  };
  for (const agent of Object.values(model.agents)) {
    if (agent.machineId !== id) continue;
    if (!online) model.agents[agent.key] = unavailable(agent);
    else if (agent.keyKind === "term" || agent.freshness === "stale") delete model.agents[agent.key];
    else if (agent.freshness === "live") model.agents[agent.key] = unavailable(agent, at);
  }
  if (!online) return;
  const byPane = new Map<string, AgentRecord>();
  for (const row of machine.rows) {
    const agent = agentOf(machine, row);
    byPane.set(row.paneId, agent);
    model.agents[agent.key] = agent;
  }
  for (const row of machine.rows) {
    const parent = row.parent_pane_id && byPane.get(row.parent_pane_id);
    if (!parent || parent.paneId === row.paneId) continue;
    const child = byPane.get(row.paneId)!;
    child.parentKey = parent.key;
    parent.helpers.push(child.key);
  }
  rollup(model, id);
}

function update(agent: AgentRecord, machine: MachineRecord, ev: Extract<OvisEvent, { kind: "seen" | "prompt" | "frame" }>): AgentRecord {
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
  const model = ev.kind === "snapshot" ? emptyWorld() : {
    ...before, agents: { ...before.agents }, machines: { ...before.machines },
  };
  model.rev = before.rev + 1;
  for (const agent of Object.values(model.agents)) {
    if (agent.awayUntil !== undefined && ev.at >= agent.awayUntil) delete model.agents[agent.key];
  }
  if (ev.kind === "snapshot") {
    for (const machine of ev.machines) replaceRoster(model, machine, ev.at);
  } else if (ev.kind === "drop" || ev.kind === "missed" || (ev.baseRev !== undefined && ev.baseRev !== before.rev)) {
    model.needsSnapshot = true;
    for (const agent of Object.values(model.agents)) model.agents[agent.key] = unavailable(agent);
    for (const pc of Object.values(model.machines)) {
      model.machines[pc.id] = { ...pc, drive: false, freshness: "stale", attention: "unknown", workspaces: {} };
    }
  } else if (!model.needsSnapshot && ev.kind === "roster") {
    replaceRoster(model, ev.machine, ev.at);
  } else if (!model.needsSnapshot && (ev.kind === "seen" || ev.kind === "prompt" || ev.kind === "frame")) {
    const changed = new Set<string>();
    for (const agent of Object.values(model.agents)) {
      const next = update(agent, model.machines[agent.machineId]!, ev);
      model.agents[agent.key] = next;
      if (agent.attention !== next.attention) changed.add(agent.machineId);
    }
    for (const id of changed) rollup(model, id);
  }
  return { model, patch: changes(before, model) };
}
