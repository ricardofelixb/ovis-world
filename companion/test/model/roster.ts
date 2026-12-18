import type { MachineRoster, RosterRow } from "../../src/model";

export function row(change: Partial<RosterRow> = {}): RosterRow {
  return {
    paneId: "p1", terminalId: "term-p1", workspaceId: "w", tabId: "t", agent: "codex", label: "Codex",
    status: "idle", session: { agent: "codex", kind: "id", value: "orbit", source: "ovis:codex" },
    target: { machineId: "local", paneId: "p1", binding: "opaque" }, targetRefusal: null, ...change,
  };
}

export function machine(rows: RosterRow[]): MachineRoster {
  return { id: "local", name: "Observatory", state: "connected", rows, drive: true, observeAck: true };
}
