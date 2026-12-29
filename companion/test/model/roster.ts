import type { MachineRoster, RosterRow } from "../../src/model";

export function row(change: Partial<RosterRow> = {}): RosterRow {
  return {
    paneId: "p1", terminalId: "term-p1", workspaceId: "w", agent: "codex", label: "Codex", status: "idle", ...change,
  };
}

export function machine(rows: RosterRow[]): MachineRoster {
  return { id: "local", name: "Observatory", state: "connected", rows, drive: true };
}
