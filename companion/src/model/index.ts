import { createHmac, randomBytes } from "node:crypto";
import { backgroundTerminal, type LiveSession, type MachineState } from "../ovis/world";
import {
  knownStatus, rollupStatus, seenFinishBody, seenFinishKey, seenTurnOf, shownStatusOfWord,
  type KnownStatus, type SeenFinish,
} from "./status";
import type { ServerMessage } from "../ovis/protocol";
import { hasCredential } from "./credentials";
import { moodOf, speciesOf, type Mood, type Species } from "./species";

export type AgentRole = "implement" | "review" | "explore";

export interface AgentPlan {
  done: number;
  total: number;
  current?: string;
}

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
  changed_at?: number;
  previewStamp?: string;
  previewRevision?: number;
  displayLabel?: string | null;
  paneName?: string;
  workspaceLabel?: string;
  snippet?: string;
  agentRole?: AgentRole;
  plan?: AgentPlan;
  contextPercent?: number;
  modelLabel?: string;
  effort?: string;
  quota?: string;
  resting?: true;
  backgroundTasks?: number;
}

export interface MachineRoster {
  id: string;
  name: string;
  state: MachineState;
  rows: readonly RosterRow[];
  drive?: boolean;
  terminalMirror?: boolean;
  observeAck?: boolean;
  speechInstalled?: boolean;
  voiceConfigured?: boolean;
}

export interface AgentRecord {
  key: string;
  keyKind: "conv" | "term";
  machineId: string;
  workspaceId: string;
  workspaceLabel?: string;
  paneId: string;
  paneName?: string;
  terminalId: string;
  label: string;
  snippet?: string;
  agentRole?: AgentRole;
  plan?: AgentPlan;
  contextPercent?: number;
  modelLabel?: string;
  effort?: string;
  quota?: string;
  resting?: true;
  backgroundTasks?: number;
  agentKind: string | null;
  species: Species;
  mood: Mood;
  attention: KnownStatus;
  changedAt?: number;
  previewStamp?: string;
  previewRevision?: number;
  finish: SeenFinish | null;
  finishSeen?: true;
  // At rest the seen label overrides both idle and done for this turn.
  restFromLabel?: true;
  needsYou: boolean;
  pendingPrompt: boolean;
  parentKey: string | null;
  helper?: true;
  helpers: string[];
  target: LiveSession["target"];
  refusal: LiveSession["targetRefusal"];
  capabilities: { send: boolean; view: boolean; speak: boolean; dictate: boolean; seen: boolean; reply_stream?: boolean; reply_final?: boolean };
  freshness: "live" | "away" | "stale";
  awayUntil?: number;
}

export interface MachineRecord {
  id: string;
  name: string;
  state: MachineState;
  drive: boolean;
  speech?: boolean;
  terminalMirror?: boolean;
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
  | { kind: "snapshot"; machines: readonly MachineRoster[]; finishes?: readonly SeenFinish[] }
  | { kind: "roster"; machine: MachineRoster; finishes?: readonly SeenFinish[] }
  | { kind: "voice"; enabled: boolean }
  | { kind: "speech"; enabled: boolean }
  | { kind: "prompt"; machineId: string; paneId: string; pending: boolean }
  | { kind: "seen"; finishes: readonly SeenFinish[] }
  | { kind: "frame"; machineId: string; frame: Extract<ServerMessage, { type: "pane-status" }> }
  | { kind: "dismiss"; key: string; machineId: string; paneId: string; terminalId: string; closed?: true }
  | { kind: "forgetMachine"; machineId: string }
);

type Collection = "agents" | "machines";
type Op = { op: "put"; collection: Collection; key: string; value: AgentRecord | MachineRecord }
  | { op: "remove"; collection: Collection; key: string };
export interface Patch { baseRev: number; rev: number; needsSnapshot: boolean; ops: Op[] }

export function emptyWorld(): WorldModel {
  return { rev: 0, needsSnapshot: false, agents: {}, machines: {} };
}

const MAX_SNIPPET_CHARS = 160;
const MAX_MODEL_CHARS = 32;
const ACCOUNT_FIELD = /\b(?:account|email|user(?:[\s_-]*name)?|login)(?:[\s_-]*(?:name|id|handle))?["']?\s*[:=]/i;
const STRUCTURED_LABEL = /^(?:\{|\[)|\{\s*"/;
const RAW_PATH_PREFIX = /^(?:[/\\]|~(?:[/\\]|$)|\.{1,2}[/\\]|[A-Za-z]:[/\\]|[^\s]+@[^\s]+:)/;
const BARE_PATH_TOKEN = /^[^\s]*[/\\][^\s]*$/;

function plainText(value: unknown): string {
  return typeof value === "string"
    ? Bun.stripANSI(value).replace(/\p{Cf}/gu, "").replace(/[\s\p{Cc}\p{Zl}\p{Zp}]+/gu, " ").trim() : "";
}

function clipText(text: string, maxChars: number): string | undefined {
  // Drop a lone surrogate if the UTF-16 slice cuts a surrogate pair.
  return text.slice(0, maxChars).replace(/\p{Cs}/gu, "").trimEnd() || undefined;
}

export function sanitizeText(value: unknown, maxChars: number): string | undefined {
  return clipText(plainText(value), maxChars);
}

export function sanitizeSnippet(value: unknown): string | undefined {
  return sanitizeText(value, MAX_SNIPPET_CHARS);
}

export function sanitizeModelLabel(value: unknown): string | undefined {
  const text = plainText(value);
  // Labels are display text, not account handles. Check before clipping.
  if (text.includes("@") || ACCOUNT_FIELD.test(text) || STRUCTURED_LABEL.test(text) || hasCredential(text)) return;
  return clipText(text, MAX_MODEL_CHARS);
}

export function sanitizeAgentRole(value: unknown): AgentRole | undefined {
  return value === "implement" || value === "review" || value === "explore" ? value : undefined;
}

export function sanitizeBackgroundTasks(value: unknown): number | undefined {
  return typeof value === "number" && Number.isSafeInteger(value) && value > 0 ? value : undefined;
}

export function sanitizeContextPercent(value: unknown): number | undefined {
  if (typeof value !== "number" || !Number.isFinite(value) || value < 0 || value > 100) return;
  return Math.round(value);
}

export function contextPercentFrom(
  context?: { used: number; window: number | null } | null,
  stateLabels?: Record<string, unknown>,
): number | undefined {
  if (context && typeof context.used === "number" && Number.isFinite(context.used) && context.used >= 0
    && typeof context.window === "number" && Number.isFinite(context.window) && context.window > 0) {
    return Math.min(100, Math.max(0, Math.round((context.used / context.window) * 100)));
  }
  return sanitizeContextPercent(stateLabels?.["agent.context"]);
}

export function sanitizePlan(plan?: { done: number; total: number; current?: string | null } | null): AgentPlan | undefined {
  if (!plan) return;
  const validCounts = Number.isSafeInteger(plan.done) && Number.isSafeInteger(plan.total)
    && plan.total > 0 && plan.done >= 0 && plan.done <= plan.total;
  if (!validCounts) return;
  const current = sanitizeSnippet(plan.current);
  return { done: plan.done, total: plan.total, ...(current && { current }) };
}

export function planSnippet(plan?: { done: number; total: number; current: string | null } | null): string | undefined {
  if (!plan) return;
  const current = sanitizeSnippet(plan.current);
  const validCounts = Number.isSafeInteger(plan.done) && Number.isSafeInteger(plan.total)
    && plan.total > 0 && plan.done >= 0 && plan.done <= plan.total;
  if (current) return validCounts ? sanitizeSnippet(`${plan.done}/${plan.total} · ${current}`) : current;
  if (validCounts) return `${plan.done}/${plan.total} ${plan.total === 1 ? "step" : "steps"}`;
}

function terminalTitleSnippet(title: string | undefined, skip?: readonly (string | null | undefined)[]): string | undefined {
  if (!title) return;
  if (RAW_PATH_PREFIX.test(title) || BARE_PATH_TOKEN.test(title) || title.includes("\\")) return;
  const lowered = title.toLowerCase();
  if (skip?.some(item => typeof item === "string" && item.trim().toLowerCase() === lowered)) return;
  return title;
}

export function paneSnippet(
  pane?: {
    agent_message?: unknown;
    plan?: { done: number; total: number; current: string | null } | null;
    terminal_title_stripped?: string | null;
    terminal_title?: string | null;
  },
  skip?: readonly (string | null | undefined)[],
): string | undefined {
  const direct = sanitizeSnippet(pane?.agent_message) ?? planSnippet(pane?.plan);
  if (direct) return direct;
  const rawTitle = sanitizeSnippet(pane?.terminal_title_stripped) ?? sanitizeSnippet(pane?.terminal_title);
  return terminalTitleSnippet(rawTitle, skip);
}

function samePlan(a?: AgentPlan, b?: AgentPlan): boolean {
  return a === b || (!!a && !!b && a.done === b.done && a.total === b.total && a.current === b.current);
}

export function statusTime(status: string, source?: { changed_at?: number; core_status_time?: { state: string; status_ms: number } }) {
  const core = source?.core_status_time;
  return source?.changed_at ?? (core?.state === status ? core.status_ms : undefined);
}

function statusOf(word: string, pendingPrompt: boolean, turn?: number, labels?: RosterRow["labels"]): {
  attention: KnownStatus; mood: Mood; pendingPrompt: boolean; needsYou: boolean;
} {
  const attention = knownStatus(shownStatusOfWord(word, turn, labels));
  return { attention, mood: moodOf(attention), pendingPrompt, needsYou: pendingPrompt || attention === "blocked" };
}

function retainSeen(next: AgentRecord, previous?: AgentRecord) {
  const { finish } = next;
  if (finish && previous?.finishSeen && previous.finish?.id === finish.id
    && seenFinishKey(finish) === seenFinishKey(previous.finish)) {
    next.finishSeen = true;
    if (next.attention === "done") Object.assign(next, statusOf("idle", next.pendingPrompt));
  } else delete next.finishSeen;
  return next;
}

// A desk preference can persist a key. Give anonymous selections a process-local
// pseudonym, never the transcript path, binding or a reusable digest of either.
const salt = randomBytes(32);
function identity(machineId: string, row: RosterRow) {
  const { paneId, session, target, targetRefusal } = row;
  const id = row.conversationId ?? (session?.kind === "id" ? session.value : undefined);
  if (!row.terminalId?.trim() || target?.machineId !== machineId || target.paneId !== paneId || !target.binding.trim() || targetRefusal) {
    return { key: `term:${machineId}:${paneId}`, keyKind: "term", label: "Terminal", target: null } as const;
  }
  const key = id?.trim() ? `conv:${machineId}:${id}` : `selection:${machineId}:` + createHmac("sha256", salt)
    .update(JSON.stringify([paneId, row.terminalId, target.binding])).digest("hex");
  return {
    key, keyKind: "conv", label: row.displayLabel || (row.label ?? row.agent ?? "Agent"),
    target: { machineId, paneId, binding: target.binding },
  } as const;
}

function agentOf(machine: MachineRoster, row: RosterRow, agents: WorldModel["agents"], readOnly: boolean): AgentRecord {
  const { paneId, terminalId, workspaceId, targetRefusal } = row;
  const { key, keyKind, label, target } = identity(machine.id, row);
  const previous = agents[key];
  const same = previous?.freshness === "live" && previous.paneId === paneId && previous.terminalId === terminalId
    && previous.target?.binding === target?.binding;
  const pending = row.pendingPrompt ?? (same && previous.pendingPrompt);
  const reader = !backgroundTerminal(row.labels) && row.agent;
  const snippet = sanitizeSnippet(row.snippet);
  const agentRole = sanitizeAgentRole(row.agentRole);
  const plan = sanitizePlan(row.plan);
  const contextPercent = sanitizeContextPercent(row.contextPercent);
  const modelLabel = sanitizeModelLabel(row.modelLabel);
  const effort = sanitizeModelLabel(row.effort);
  const quota = sanitizeModelLabel(row.quota);
  const backgroundTasks = sanitizeBackgroundTasks(row.backgroundTasks);
  const agent: AgentRecord = {
    key, keyKind,
    machineId: machine.id, workspaceId, paneId, terminalId, agentKind: row.agent,
    species: speciesOf(row.agent, row.provider),
    label, target,
    ...(snippet && { snippet }),
    ...(agentRole && { agentRole }),
    ...(plan && { plan }),
    ...(contextPercent !== undefined && { contextPercent }),
    ...(modelLabel && { modelLabel }),
    ...(effort && { effort }),
    ...(quota && { quota }),
    ...(row.resting && { resting: true }),
    ...(backgroundTasks !== undefined && { backgroundTasks }),
    ...(row.paneName && { paneName: row.paneName }),
    ...(row.workspaceLabel && { workspaceLabel: row.workspaceLabel }),
    ...(row.changed_at !== undefined && { changedAt: row.changed_at }),
    ...(row.previewStamp && { previewStamp: row.previewStamp, previewRevision: row.previewRevision }),
    refusal: targetRefusal && { code: targetRefusal.code, message: targetRefusal.message },
    ...(row.resting ? statusOf("idle", false) : statusOf(row.status, pending, row.turn, row.labels)),
    finish: seenFinishBody({ pc: machine.id, pane: paneId, epoch: row.finish_epoch, id: row.finish_id }),
    freshness: "live", parentKey: null, helpers: [], ...(row.parent_pane_id && { helper: true as const }),
    capabilities: readOnly ? { send: false, view: !!machine.observeAck, seen: !!target, reply_final: !!target && !!reader,
      speak: !!machine.speechInstalled, dictate: !!machine.voiceConfigured } : {
      send: !!target && !!machine.drive && !pending, view: !!machine.observeAck, seen: true,
      reply_stream: !!reader && ["codex", "claude", "opencode", "acp"].includes(reader),
      reply_final: !!reader,
      speak: !!machine.speechInstalled, dictate: !!machine.voiceConfigured,
    },
  };
  if (readOnly) return previous?.terminalId === terminalId ? retainSeen(agent, previous) : agent;
  if (row.resting) return agent;
  if (seenTurnOf(row.labels) === null) return same ? retainSeen(agent, previous) : agent;
  if (row.status === "idle" || row.status === "done") agent.restFromLabel = true;
  return agent;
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
  const workspaces: Record<string, KnownStatus> = Object.fromEntries(
    Array.from(groups, ([key, agents]): [string, KnownStatus] => [key, status(agents)]),
  );
  model.machines[id] = { ...model.machines[id]!, attention: status(live), workspaces };
}

function unavailable(agent: AgentRecord, awayAt?: number): AgentRecord {
  const {
    workspaceLabel, paneName, snippet: _snippet, agentRole: _agentRole, plan: _plan,
    contextPercent: _contextPercent, modelLabel: _modelLabel, effort: _effort, quota: _quota, backgroundTasks: _backgroundTasks,
    ...rest
  } = agent;
  // Confirmed conversations can also carry the pane's name in their legacy label.
  if (rest.label === paneName) rest.label = "Terminal";
  return {
    ...rest, target: null, parentKey: null, helpers: [], needsYou: false, pendingPrompt: false,
    freshness: awayAt === undefined ? "stale" : "away",
    ...(awayAt === undefined ? {} : { awayUntil: awayAt + 5 * 60_000 }),
    capabilities: { send: false, view: false, speak: false, dictate: false, seen: false },
  };
}

function replaceRoster(model: WorldModel, machine: MachineRoster, at: number, readOnly: boolean, previous = model.agents) {
  const { id, name, state } = machine;
  const online = state === "connected";
  model.machines[id] = {
    id, name, state, ...(online && machine.speechInstalled && { speech: true }), drive: online && !!machine.drive, freshness: online ? "live" : "stale",
    ...(machine.terminalMirror && { terminalMirror: true }),
    attention: "unknown", workspaces: {},
  };
  const next = online ? machine.rows.map(row => agentOf(machine, row, previous, readOnly)) : [];
  const present = new Set(next.map(agent => agent.key));
  for (const agent of Object.values(model.agents)) {
    if (agent.machineId !== id || present.has(agent.key)) continue;
    if (!online) model.agents[agent.key] = unavailable(agent);
    else if (agent.keyKind === "term" || agent.freshness === "stale") delete model.agents[agent.key];
    else if (agent.freshness === "live") model.agents[agent.key] = unavailable(agent, at);
  }
  if (!online) return;
  for (const agent of next) model.agents[agent.key] = agent;
  linkHelpers(machine, next);
  rollup(model, id);
}

function linkHelpers(machine: MachineRoster, agents: AgentRecord[]) {
  const byPane = new Map(agents.map(agent => [agent.paneId, agent]));
  for (const row of machine.rows) {
    const parent = row.parent_pane_id && byPane.get(row.parent_pane_id);
    if (!parent || parent.paneId === row.paneId) continue;
    const child = byPane.get(row.paneId)!;
    child.parentKey = parent.key;
    parent.helpers.push(child.key);
  }
}

type AttentionEvent = Extract<OvisEvent, { kind: "seen" | "prompt" | "frame" }>;

function update(agent: AgentRecord, machine: MachineRecord, ev: AttentionEvent): AgentRecord {
  if (agent.freshness !== "live") return agent;
  if (ev.kind === "seen") {
    const { finish } = agent;
    if (finish && agent.attention === "done" && ev.finishes.some(f =>
      f.id >= finish.id && seenFinishKey(f) === seenFinishKey(finish))) {
      return { ...agent, ...statusOf("idle", agent.pendingPrompt), finishSeen: true };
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
  // Frames don't carry turn labels. Reuse the roster decision on
  // repeats, including plan/context updates that omit the finish entirely.
  const sameEpoch = frame.finish_epoch === undefined || frame.finish_epoch === agent.finish?.epoch;
  const sameFinish = sameEpoch && (frame.finish_id === undefined || frame.finish_id === agent.finish?.id);
  const atRest = frame.agent_status === "idle" || frame.agent_status === "done";
  const sameStatus = frame.agent_status === agent.attention || (atRest && (agent.restFromLabel || agent.finishSeen));
  const nextSnippet = frame.plan !== undefined ? planSnippet(frame.plan) : agent.snippet;
  const nextPlan = frame.plan !== undefined ? sanitizePlan(frame.plan) : agent.plan;
  const nextContextPercent = frame.context !== undefined ? contextPercentFrom(frame.context) : agent.contextPercent;
  const nextBackgroundTasks = frame.background_tasks !== undefined
    ? sanitizeBackgroundTasks(frame.background_tasks) : agent.backgroundTasks;
  const liveFields = {
    ...(nextSnippet !== undefined && { snippet: nextSnippet }),
    ...(nextPlan !== undefined && { plan: nextPlan }),
    ...(nextContextPercent !== undefined && { contextPercent: nextContextPercent }),
    ...(nextBackgroundTasks !== undefined && { backgroundTasks: nextBackgroundTasks }),
  };
  if (sameFinish && sameStatus) {
    const nextChangedAt = frame.changed_at !== undefined ? frame.changed_at : agent.changedAt;
    if (nextChangedAt === agent.changedAt && nextSnippet === agent.snippet && samePlan(nextPlan, agent.plan)
      && nextContextPercent === agent.contextPercent && nextBackgroundTasks === agent.backgroundTasks) return agent;
    const {
      snippet: _previousSnippet, plan: _previousPlan, contextPercent: _previousContext,
      backgroundTasks: _previousBg, ...rest
    } = agent;
    return {
      ...rest,
      ...(nextChangedAt !== undefined && { changedAt: nextChangedAt }),
      ...liveFields,
    };
  }
  const finish = seenFinishBody({ pc: machine.id, pane: agent.paneId, epoch: frame.finish_epoch, id: frame.finish_id });
  const {
    // A status transition may advance the terminal turn. Frames have no revision.
    previewRevision: _previousRevision, restFromLabel, changedAt: previousTime, snippet: _previousSnippet, plan: _previousPlan,
    contextPercent: _previousContext, backgroundTasks: _previousBg, ...next
  } = agent;
  const changedAt = statusTime(frame.agent_status, frame);
  return retainSeen({ ...next, ...statusOf(frame.agent_status, agent.pendingPrompt), finish,
    ...(changedAt !== undefined && { changedAt }), ...liveFields }, agent);
}

function updateAttention(model: WorldModel, ev: AttentionEvent) {
  const changed = new Set<string>();
  for (const agent of Object.values(model.agents)) {
    const next = update(agent, model.machines[agent.machineId]!, ev);
    model.agents[agent.key] = next;
    if (agent.attention !== next.attention) changed.add(agent.machineId);
  }
  for (const id of changed) rollup(model, id);
}

function invalidate(model: WorldModel) {
  model.needsSnapshot = true;
  for (const agent of Object.values(model.agents)) model.agents[agent.key] = unavailable(agent);
  for (const pc of Object.values(model.machines)) {
    model.machines[pc.id] = { ...pc, drive: false, freshness: "stale", attention: "unknown", workspaces: {} };
  }
}

export function reduce(before: WorldModel, ev: OvisEvent, { readOnly = false } = {}): { model: WorldModel; patch: Patch } {
  const gap = ev.baseRev !== undefined && ev.baseRev !== before.rev;
  const model = ev.kind === "snapshot" && !gap ? emptyWorld() : {
    ...before, agents: { ...before.agents }, machines: { ...before.machines },
  };
  model.rev = before.rev + 1;
  for (const agent of Object.values(model.agents)) {
    if (agent.awayUntil !== undefined && ev.at >= agent.awayUntil) delete model.agents[agent.key];
  }
  if (gap || ev.kind === "drop" || ev.kind === "missed") {
    invalidate(model);
  } else if (!model.needsSnapshot && ev.kind !== "tick") {
    if (ev.kind === "roster" || ev.kind === "snapshot") {
      const machines = ev.kind === "roster" ? [ev.machine] : ev.machines;
      if (readOnly && ev.kind === "snapshot") {
        // A core snapshot has no terminals from unreachable machines.
        const offline = new Set(machines.filter(machine => machine.state !== "connected").map(machine => machine.id));
        for (const agent of Object.values(before.agents)) {
          if (offline.has(agent.machineId)) model.agents[agent.key] = agent;
        }
      }
      for (const machine of machines) replaceRoster(model, machine, ev.at, readOnly, readOnly ? before.agents : model.agents);
      if (ev.finishes?.length) updateAttention(model, { kind: "seen", at: ev.at, finishes: ev.finishes });
    } else if (ev.kind === "voice") {
      for (const a of Object.values(model.agents)) {
        if (a.freshness === "live" && a.capabilities.dictate !== ev.enabled) {
          model.agents[a.key] = { ...a, capabilities: { ...a.capabilities, dictate: ev.enabled } };
        }
      }
    } else if (ev.kind === "speech") {
      for (const a of Object.values(model.agents)) {
        if (a.freshness === "live" && a.capabilities.speak !== ev.enabled) {
          model.agents[a.key] = { ...a, capabilities: { ...a.capabilities, speak: ev.enabled } };
        }
      }
      for (const { speech, ...pc } of Object.values(model.machines)) {
        if (pc.freshness === "live" && !!speech !== ev.enabled) model.machines[pc.id] = { ...pc, ...(ev.enabled && { speech: true }) };
      }
    } else if (ev.kind === "forgetMachine") {
      delete model.machines[ev.machineId];
      for (const agent of Object.values(model.agents)) {
        if (agent.machineId === ev.machineId) delete model.agents[agent.key];
      }
    } else if (ev.kind === "dismiss") {
      const target = model.agents[ev.key];
      if (target && target.machineId === ev.machineId && target.paneId === ev.paneId && target.terminalId === ev.terminalId) {
        delete model.agents[ev.key];
        for (const other of Object.values(model.agents)) {
          if (other.parentKey === ev.key) model.agents[other.key] = { ...other, parentKey: null };
          else if (other.helpers.includes(ev.key)) {
            model.agents[other.key] = { ...other, helpers: other.helpers.filter(k => k !== ev.key) };
          }
        }
        if (model.machines[ev.machineId]) rollup(model, ev.machineId);
      }
    } else updateAttention(model, ev);
  }
  return { model, patch: changes(before, model) };
}
