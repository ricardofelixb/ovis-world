import { createHash, randomBytes } from "node:crypto";
import { isDeepStrictEqual } from "node:util";
import type { MachineRoster, OvisEvent, RosterRow } from "../model";
import { agentKind, agentLabel } from "./agents";

export type Publish = (event: OvisEvent) => void;
type Status = { app?: string | null; state: string };
export type Terminal = {
  address: string;
  state: "live" | "finished";
  created_ms: number;
  cwd: string;
  argv: string[];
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
const now = () => Math.floor(performance.now());
const workspaceSalt = randomBytes(32);
const lost = (terminal: Terminal) => terminal.state === "live" && terminal.pid == null && !!terminal.reason;

function row(machineId: string, paneId: string, terminal: Terminal): RosterRow | undefined {
  if (terminal.state !== "live" || lost(terminal)) return;
  const kind = agentKind(terminal);
  if (!kind) return;
  const cwd = terminal.foreground?.cwd || terminal.cwd;
  const workspaceId = "hc-" + createHash("sha256").update(workspaceSalt).update(cwd).digest("hex").slice(0, 24);
  const folder = cwd.split(/[\\/]/).filter(Boolean).at(-1) ?? "";
  const workspaceLabel = Bun.stripANSI(folder).replace(/[\p{Cc}\p{Cf}]/gu, "").slice(0, 64).replace(/\p{Cs}/gu, "").trim();
  const terminalId = `${paneId}:${terminal.created_ms}`;
  const status = terminal.status?.state ?? Object.values(terminal.records ?? {})[0]?.state ?? "unknown";
  return {
    paneId, terminalId, conversationId: paneId, workspaceId, tabId: paneId,
    ...(workspaceLabel && { workspaceLabel }),
    agent: kind, label: agentLabel(kind), status: status === "error" ? "blocked" : status,
    target: { machineId, paneId, binding: terminalId }, targetRefusal: null, session: null,
    turn: terminal.turn, finish_id: terminal.turn, finish_epoch: String(terminal.created_ms),
    changed_at: terminal.status_ms ?? undefined,
  };
}

export class HcRoster {
  private seq = -1;
  private terminals = new Map<string, Terminal>();
  private links = new Map<string, Link>();
  private published = new Map<string, MachineRoster>();
  private seated = new Map<string, string>();
  private readonly direct: Link;

  constructor(id: string, name: string, private readonly publish: Publish) {
    this.direct = { id: id === "__proto__" ? `hc:${id}` : id, name, state: "connected" };
  }

  private remoteId(prefix: string) { return prefix === this.direct.id || prefix === "__proto__" ? `hc:${prefix}` : prefix; }

  private location(address: string) {
    const slash = address.indexOf("/");
    return slash < 0 ? { machineId: this.direct.id, paneId: address } : {
      machineId: this.remoteId(address.slice(0, slash)), paneId: address.slice(slash + 1),
    };
  }

  terminal(machineId: string, paneId: string): Terminal | undefined {
    if (this.links.get(machineId)?.state !== "connected") return;
    const address = machineId === this.direct.id ? paneId : `${machineId.replace(/^hc:/, "")}/${paneId}`;
    const terminal = this.terminals.get(address);
    if (terminal?.state === "live" && !lost(terminal)) return terminal;
  }

  private replace({ seq, terminals }: TerminalSnapshot) {
    this.seq = seq;
    this.terminals = new Map(terminals.map(terminal => [terminal.address, terminal]));
  }

  start(snapshot: TerminalSnapshot, machines: Machine[]) {
    this.replace(snapshot);
    this.readMachines(machines);
    this.publishSnapshot();
  }

  missed(snapshot: TerminalSnapshot) {
    if (snapshot.seq < this.seq) return;
    this.replace(snapshot);
    const next = this.rosters();
    if (!isDeepStrictEqual(next, this.published)) this.publishSnapshot(next);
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

  updateMachines(machines: Machine[]) {
    this.readMachines(machines);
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
    for (const link of links) rosters.set(link.id, { ...link, rows: [] });
    for (const [address, terminal] of this.terminals) {
      const { machineId, paneId } = this.location(address);
      const machine = rosters.get(machineId);
      if (machine?.state !== "connected") continue;
      const next = row(machineId, paneId, terminal);
      if (next) machine.rows.push(next);
    }
    for (const machine of rosters.values()) machine.rows.sort((a, b) => a.paneId.localeCompare(b.paneId));
    return rosters;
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

  private dismiss(address: string, previous: Terminal) {
    const { machineId, paneId } = this.location(address);
    // Dismiss only the published seat for this terminal, not a later occupant.
    const terminalId = this.seated.get(address);
    this.seated.delete(address);
    if (terminalId === `${paneId}:${previous.created_ms}` && this.links.get(machineId)?.state === "connected") {
      this.publish({ kind: "dismiss", key: `conv:${machineId}:${paneId}`, machineId, paneId, terminalId, at: now() });
    }
  }

  apply({ seq, type, terminal: address, data }: TerminalEvent) {
    if (seq <= this.seq) return;
    this.seq = seq;
    if (!address) return;
    const previous = this.terminals.get(address);
    const { machineId } = this.location(address);
    if (type === "created" || type === "restarted") {
      this.terminals.set(address, { ...data as Terminal, address });
    } else if (previous) {
      if (type === "removed" || type === "finished") {
        this.terminals.delete(address);
        this.dismiss(address, previous);
      } else if (type === "foreground") {
        this.terminals.set(address, { ...previous, foreground: data as Terminal["foreground"] });
      } else if (type === "lost") {
        this.terminals.set(address, { ...previous, ...data as Partial<Terminal>, pid: null, foreground: null });
      } else if (type === "turn") {
        this.terminals.set(address, { ...previous, turn: (data as { turn: number }).turn });
      } else if (["status", "keep", "title", "labels", "size"].includes(type)) {
        this.terminals.set(address, { ...previous, ...data as Partial<Terminal> });
      } else return;
    } else return;
    if (!this.links.has(machineId)) return;
    const current = this.terminals.get(address);
    if (previous && current && (type === "status" || type === "foreground") && !lost(current) && !agentKind(current)) {
      this.dismiss(address, previous);
    }
    this.publishRoster(machineId, this.rosters(machineId).get(machineId)!);
  }
}
