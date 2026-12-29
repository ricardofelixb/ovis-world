import { createHash } from "node:crypto";
import { isDeepStrictEqual } from "node:util";
import { paneSnippet, sanitizeContextPercent, sanitizeSnippet, type AgentRecord, type MachineRoster, type WorldEvent, type RosterRow } from "../model";
import { isAbsolutePath } from "../terminal/paths";
import { statusText } from "./screen-text";
import { agentKind, agentLabel } from "./agents";
import { roomOf, type RoomDocument } from "./rooms";

export type Publish = (event: WorldEvent) => void;
type Status = { app?: string | null; state: string; msg?: string | null; title?: string | null };
export type Terminal = {
  address: string;
  state: "live" | "finished";
  created_ms: number;
  cwd: string;
  argv: string[];
  parent?: string | null;
  pid?: number | null;
  reason?: string | null;
  foreground?: { pid?: number; name: string; argv: string[]; cwd?: string | null } | null;
  status?: Status | null;
  records?: Record<string, Status>;
  reported?: boolean;
  status_ms?: number | null;
  turn?: number;
  cols?: number;
  rows?: number;
  title?: string | null;
  keep?: boolean;
  labels?: Record<string, string>;
  exit_code?: number | null;
  signal?: number | null;
  finished_ms?: number | null;
};
export type Machine = { name: string; state: string };
export type TerminalSnapshot = { seq: number; terminals: Terminal[] };
export type TerminalEvent = { seq: number; type: string; terminal?: string; data: unknown };

type Link = Omit<MachineRoster, "rows">;
type Documents = Map<string | undefined, RoomDocument>;
type TrackedTerminal = Terminal & { advanced?: boolean; pendingTurn?: boolean };
const statusWord = (terminal: Terminal) => terminal.status?.state ?? Object.values(terminal.records ?? {})[0]?.state ?? "unknown";
const atRest = (word: string) => word === "idle" || word === "done";
const binding = (pane: string, terminal: Terminal) => `${pane}:${terminal.created_ms}`;
const now = () => Math.floor(performance.now());
const lost = (terminal: Terminal) => terminal.state === "live" && terminal.pid == null && !!terminal.reason;
export const isLiveTerminal = (terminal: Terminal) => terminal.state === "live" && !lost(terminal);
export const isResting = (terminal: Terminal) => terminal.status?.state === "sleeping"
  || !!terminal.foreground?.argv.some(arg => arg.split(/[\\/]/).at(-1) === "alma-rest.sh");

function row(machineId: string, paneId: string, terminal: TrackedTerminal, doc: RoomDocument | undefined,
  kind: string, resting: boolean): RosterRow {
  const { status, labels } = terminal;
  const room = roomOf({ address: paneId, cwd: terminal.cwd, labels }, doc);
  const terminalId = binding(paneId, terminal);
  const tabId = labels?.["herdr.tab"];
  const paneName = doc?.paneNames.get(paneId) ?? (tabId ? doc?.tabNames.get(tabId) : undefined);
  const word = statusWord(terminal);
  const settling = atRest(word) && terminal.pendingTurn;
  const shown = resting || settling ? "idle" : word === "error" ? "blocked" : word === "idle" && terminal.advanced ? "done" : word;
  const snippet = resting ? "Sleeping" : sanitizeSnippet(statusText(status?.msg))
    ?? paneSnippet({ terminal_title: statusText(status?.title) }) ?? paneSnippet({ terminal_title: statusText(terminal.title) });
  const context = labels?.["agent.context"]?.trim();
  const seen = labels?.["herdr.seen"];
  return {
    paneId, terminalId, workspaceId: room.id, workspaceLabel: room.name,
    paneName: paneName && ![paneId, terminalId, room.id, machineId].includes(paneName) ? paneName : undefined,
    previewStamp: createHash("sha256").update(JSON.stringify([terminalId, kind])).digest("hex"),
    agent: kind, label: agentLabel(kind), status: shown,
    ...(resting && { resting: true }), snippet, modelLabel: labels?.["agent.model"],
    contextPercent: context ? sanitizeContextPercent(Number(context)) : undefined,
    effort: labels?.["agent.effort"], quota: labels?.["agent.quota"],
    ...(!settling && seen !== undefined && { labels: { "herdr.seen": seen } }),
    turn: terminal.turn, finish_id: terminal.turn, finish_epoch: String(terminal.created_ms),
    changed_at: terminal.status_ms ?? undefined,
  };
}

function inheritRooms(rows: RosterRow[]) {
  const byPane = new Map(rows.map(row => [row.paneId, row]));
  const leads = new Map<RosterRow, RosterRow>();
  for (const row of rows) {
    const path = new Set<RosterRow>();
    let lead = row;
    while (!leads.has(lead)) {
      if (path.has(lead)) {
        // Match seating's deterministic lead if parent links contain a cycle.
        let inCycle = false;
        for (const member of path) {
          if (member === lead) inCycle = true;
          if (inCycle && member.paneId < lead.paneId) lead = member;
        }
        break;
      }
      path.add(lead);
      if (!lead.parent_pane_id) break;
      lead = byPane.get(lead.parent_pane_id)!;
    }
    lead = leads.get(lead) ?? lead;
    for (const member of path) leads.set(member, lead);
  }
  return rows.map(row => {
    const lead = leads.get(row)!;
    return row === lead ? row : { ...row, workspaceId: lead.workspaceId, workspaceLabel: lead.workspaceLabel,
      paneName: row.paneName === lead.workspaceId ? undefined : row.paneName };
  });
}

export class HcRoster {
  private seq = -1;
  private terminals = new Map<string, TrackedTerminal>();
  private links = new Map<string, Link>();
  private published = new Map<string, MachineRoster>();
  private seated = new Map<string, string>();
  private harnesses = new Map<string, { created: number; kind: string }>();
  private documents: Documents = new Map();
  private readonly direct: Link;

  constructor(id: string, name: string, private readonly publish: Publish) {
    this.direct = { id: id === name || id === "__proto__" ? `hc:${id}` : id, name, state: "connected" };
  }

  private remoteId(prefix: string) {
    const id = `hc:${prefix}`;
    return id === this.direct.id ? `hc:${id}` : id;
  }

  private location(address: string) {
    const slash = address.indexOf("/");
    return slash < 0 ? { machineId: this.direct.id, paneId: address } : {
      machineId: this.remoteId(address.slice(0, slash)), paneId: address.slice(slash + 1),
    };
  }

  terminal(machineId: string, paneId: string): Terminal | undefined {
    const machine = this.hireMachine(machineId);
    if (!machine) return;
    const address = machine.on === undefined ? paneId : `${machine.on}/${paneId}`;
    const terminal = this.terminals.get(address);
    if (terminal && isLiveTerminal(terminal)) return terminal;
  }

  terminalFor(agent: Pick<AgentRecord, "machineId" | "paneId" | "terminalId" | "target">): Terminal | undefined {
    const { machineId, paneId, terminalId, target } = agent;
    const terminal = this.terminal(machineId, paneId);
    if (terminal && target?.binding === terminalId && binding(paneId, terminal) === terminalId) return terminal;
  }

  roomCheckout(machineId: string, workspaceId: string) {
    const machine = this.hireMachine(machineId);
    if (!machine) return this.links.has(machineId) ? null : undefined;
    const rows = this.published.get(machineId)?.rows.filter(row => row.workspaceId === workspaceId);
    if (!rows?.length) return;
    const { on, spaces } = machine;
    const folder = spaces?.get(workspaceId)?.folder;
    const lead = rows.find(row => !row.parent_pane_id) ?? rows[0]!; // rows are in stable pane order
    const cwd = isAbsolutePath(folder) ? folder : this.terminal(machineId, lead.paneId)?.cwd;
    if (isAbsolutePath(cwd)) return { on, cwd };
  }

  private replace({ seq, terminals }: TerminalSnapshot) {
    this.seq = seq;
    this.terminals = new Map(terminals.map(terminal => {
      const previous = this.terminals.get(terminal.address);
      const advanced = previous?.created_ms === terminal.created_ms && !!(previous.advanced || (terminal.turn ?? 0) > (previous.turn ?? 0));
      return [terminal.address, { ...terminal, advanced }];
    }));
  }

  start(snapshot: TerminalSnapshot, machines: Machine[], documents: Documents = new Map()) {
    this.replace(snapshot);
    this.readMachines(machines);
    this.documents = documents;
    this.pruneHarnesses();
    this.publishSnapshot();
  }

  canReplace(seq: number) { return seq >= this.seq; }

  missed(snapshot: TerminalSnapshot, machines?: Machine[], documents = this.documents) {
    if (!this.canReplace(snapshot.seq)) return;
    this.replace(snapshot);
    if (machines) this.readMachines(machines);
    this.documents = documents;
    this.pruneHarnesses();
    const next = this.rosters();
    if (!isDeepStrictEqual(next, this.published)) this.publishSnapshot(next);
  }

  hasConnectedMachine(on?: string) {
    return this.links.get(on === undefined ? this.direct.id : this.remoteId(on))?.state === "connected";
  }

  hireMachine(id: string) {
    const link = this.links.get(id);
    if (link?.state !== "connected") return;
    const on = id === this.direct.id ? undefined : link.name;
    return { on, name: link.name, spaces: this.documents.get(on)?.spaces };
  }

  updateDocument(on: string | undefined, document: RoomDocument) {
    this.documents.set(on, document);
    const id = on === undefined ? this.direct.id : this.remoteId(on);
    if (this.links.has(id)) this.publishRoster(id, this.rosters(id).get(id)!);
  }

  private pruneHarnesses() {
    for (const [address, { created }] of this.harnesses) {
      const link = this.links.get(this.location(address).machineId);
      if (!link || (link.state === "connected" && this.terminals.get(address)?.created_ms !== created)) {
        this.harnesses.delete(address);
      }
    }
  }

  private readMachines(machines: Machine[]) {
    const links = new Map([[this.direct.id, this.direct]]);
    for (const machine of machines) {
      const id = this.remoteId(machine.name);
      const state = machine.state === "connected" ? "connected" : machine.state === "connecting" ? "connecting" : "disconnected";
      links.set(id, { id, name: machine.name, state });
    }
    this.links = links;
    for (const address of this.terminals.keys()) {
      if (!links.has(this.location(address).machineId)) this.terminals.delete(address);
    }
  }

  isNew(seq: number) { return seq > this.seq; }

  updateMachines(machines: Machine[], documents?: Documents) {
    this.readMachines(machines);
    this.pruneHarnesses();
    for (const [on, document] of documents ?? []) this.documents.set(on, document);
    for (const on of this.documents.keys()) {
      if (!this.hasConnectedMachine(on)) this.documents.delete(on);
    }
    for (const id of this.published.keys()) {
      if (this.links.has(id)) continue;
      this.published.delete(id);
      this.publish({ kind: "forgetMachine", machineId: id, at: now() });
    }
    for (const address of this.seated.keys()) {
      if (!this.links.has(this.location(address).machineId)) this.seated.delete(address);
    }
    for (const [id, machine] of this.rosters()) this.publishRoster(id, machine);
  }

  private rosters(id?: string) {
    const rosters = new Map<string, MachineRoster & { rows: RosterRow[] }>();
    const links = id === undefined ? this.links.values() : [this.links.get(id)!];
    for (const link of links) {
      const connected = link.state === "connected";
      rosters.set(link.id, { ...link, drive: connected, rows: [] });
    }
    for (const [address, terminal] of this.terminals) {
      const { machineId, paneId } = this.location(address);
      const machine = rosters.get(machineId);
      if (machine?.state !== "connected" || terminal.state !== "live" || lost(terminal)) continue;
      const resting = isResting(terminal);
      const remembered = this.harnesses.get(address);
      const kind = resting ? (remembered?.created === terminal.created_ms ? remembered.kind : "agent") : agentKind(terminal);
      if (!kind) continue;
      if (!resting) this.harnesses.set(address, { created: terminal.created_ms, kind });
      const doc = this.documents.get(machineId === this.direct.id ? undefined : machine.name);
      machine.rows.push(row(machineId, paneId, terminal, doc, kind, resting));
    }
    for (const machine of rosters.values()) {
      this.linkParents(machine);
      machine.rows = inheritRooms(machine.rows).sort((a, b) => a.paneId.localeCompare(b.paneId));
    }
    return rosters;
  }

  private linkParents(machine: MachineRoster & { rows: RosterRow[] }) {
    const prefix = machine.id === this.direct.id ? "" : `${machine.name}/`;
    const byAddress = new Map(machine.rows.map(row => [prefix + row.paneId, row]));
    const throughShell = new Map<string, RosterRow | undefined>();
    for (const [address, row] of byAddress) {
      const path = new Set<string>();
      let parent = this.terminals.get(address)?.parent;
      let found: RosterRow | undefined;
      while (parent) {
        const qualified = parent.includes("/") ? parent : prefix + parent;
        if (this.location(qualified).machineId !== machine.id || path.has(qualified)) break;
        found = byAddress.get(qualified);
        if (found) break;
        if (throughShell.has(qualified)) { found = throughShell.get(qualified); break; }
        path.add(qualified);
        parent = this.terminals.get(qualified)?.parent;
      }
      for (const shell of path) throughShell.set(shell, found);
      if (found && found !== row) row.parent_pane_id = found.paneId;
    }
  }

  private publishSnapshot(machines: Map<string, MachineRoster> = this.rosters()) {
    this.published = machines;
    this.seated.clear();
    for (const machine of machines.values()) this.rememberSeats(machine);
    this.publish({ kind: "snapshot", machines: [...machines.values()], at: now() });
  }

  private publishRoster(id: string, machine: MachineRoster) {
    if (isDeepStrictEqual(this.published.get(id), machine)) return;
    this.published.set(id, machine);
    this.rememberSeats(machine);
    this.publish({ kind: "roster", machine, at: now() });
  }

  private rememberSeats(machine: MachineRoster) {
    for (const row of machine.rows) {
      const address = machine.id === this.direct.id ? row.paneId : `${machine.name}/${row.paneId}`;
      this.seated.set(address, row.terminalId);
    }
  }

  private dismiss(address: string, previous: Terminal, closed = false) {
    const { machineId, paneId } = this.location(address);
    // Dismiss only the published seat for this terminal, not a later occupant.
    const terminalId = this.seated.get(address);
    this.seated.delete(address);
    if (terminalId === binding(paneId, previous) && this.links.get(machineId)?.state === "connected") {
      this.publish({ kind: "dismiss", key: `conv:${machineId}:${paneId}`, machineId, paneId, terminalId, at: now(), ...(closed && { closed: true }) });
    }
  }

  apply({ seq, type, terminal: address, data }: TerminalEvent) {
    if (seq <= this.seq) return;
    this.seq = seq;
    if (!address) return;
    const previous = this.terminals.get(address);
    const { machineId } = this.location(address);
    if (type === "created" || type === "restarted") {
      const current = { ...data as Terminal, address };
      if (current.created_ms !== previous?.created_ms) this.harnesses.delete(address);
      this.terminals.set(address, current);
    } else if (previous) {
      if (type === "removed" || type === "finished") {
        this.terminals.delete(address);
        if (this.links.get(machineId)?.state === "connected") this.harnesses.delete(address);
        this.dismiss(address, previous, true);
      } else if (type === "foreground") {
        this.terminals.set(address, { ...previous, foreground: data as Terminal["foreground"] });
      } else if (type === "lost") {
        this.terminals.set(address, { ...previous, ...data as Partial<Terminal>, pid: null, foreground: null });
      } else if (type === "turn") {
        const { turn } = data as { turn: number };
        this.terminals.set(address, { ...previous, turn, pendingTurn: false, advanced: previous.advanced || turn > (previous.turn ?? 0) });
      } else if (type === "labels") {
        this.terminals.set(address, { ...previous, labels: (data as Pick<Terminal, "labels">).labels });
      } else if (["status", "keep", "title", "size"].includes(type)) {
        const current = { ...previous, ...data as Partial<Terminal> };
        // Core reports status before it advances the turn. Don't show the old finish again.
        if (type === "status" && statusWord(previous) === "working" && atRest(statusWord(current))) current.pendingTurn = true;
        this.terminals.set(address, current);
      } else return;
    } else return;
    if (!this.links.has(machineId)) return;
    const current = this.terminals.get(address);
    if (previous && current && (type === "status" || type === "foreground") && !lost(current)
      && !isResting(current) && !agentKind(current)) {
      this.dismiss(address, previous);
    }
    this.publishRoster(machineId, this.rosters(machineId).get(machineId)!);
  }
}
