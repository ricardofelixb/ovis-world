import { parse } from "yaml";
import type { ServerMessage, SessionSnapshot } from "../../src/ovis/protocol";

interface Row {
  pane: string;
  conversation: string;
  agent?: string;
  status: "idle" | "blocked" | "working" | "done";
  confirmed?: boolean;
  finish_id?: number;
  changed_at?: number;
  parent_pane_id?: string;
  revision?: number;
}

type Step = { at_ms: number } & (
  | { roster: Row[] }
  | { drop: true }
  | { emit: ServerMessage }
  | { expect: string }
  | { prompt: { pane: string; question: string | null } }
  | { send_error: "input_draft" | "pending_target_changed" | "session_target_unsupported" | "outcome_unknown" }
);
export interface Scenario {
  runtime: "hc" | "pty-cli";
  steps: Step[];
}

export async function loadScenario(name: string): Promise<Scenario> {
  if (!/^[a-z0-9-]+$/.test(name)) throw new Error("Invalid scenario name");
  const file = Bun.file(new URL(`../../../contracts/scenarios/${name}.yaml`, import.meta.url));
  return parse(await file.text());
}

export function snapshot(rows: Row[], revision: number, previous?: SessionSnapshot): SessionSnapshot {
  function selection(pane: string, conversation: string) {
    const last = previous?.panes.find(p => p.pane_id === pane)?.agent_session;
    if (last?.value === conversation && last.selection) return last.selection;
    return `${conversation}-${revision}`;
  }
  const group = { workspace_id: "w", focused: true, label: "Observatory", number: 1, pane_count: rows.length, agent_status: rows[0]?.status ?? "idle" };
  const panes = rows.map(({ pane, conversation, agent = "codex", status, confirmed, finish_id, changed_at, parent_pane_id, revision: paneRevision }, i) => ({
    workspace_id: "w", tab_id: "t", pane_id: pane, terminal_id: `term-${pane}`, focused: i === 0, revision: paneRevision ?? revision,
    agent, agent_status: status, finish_id, changed_at, parent_pane_id,
    agent_session: !conversation ? undefined : { agent, kind: "id", value: conversation, source: `ovis:${agent}`,
      selection: confirmed === false ? undefined : selection(pane, conversation) },
  }));
  return {
    protocol: 22, version: "1.0.0", herdr_lifetime: "observatory", finish_epoch: "shift", layouts: [],
    panes, agents: panes, tabs: [{ ...group, tab_id: "t", label: "1" }],
    workspaces: [{ ...group, active_tab_id: "t", tab_count: 1 }],
  };
}
