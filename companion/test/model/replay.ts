import { emptyWorld, reduce, type OvisEvent, type WorldModel } from "../../src/model";
import { sessionBinding, type SessionSnapshot } from "../../src/ovis/protocol";
import { loadScenario, snapshot } from "../fake-ovis/scenario";
import { machine } from "./roster";

// These fixtures report Codex only. Use the SDK's binding rule and the fake
// host's passive-roster refusal, without opening a socket or reading a pane.
function roster(data: SessionSnapshot) {
  return machine(data.panes.map(pane => {
    const binding = sessionBinding(pane, data.herdr_lifetime);
    return {
      paneId: pane.pane_id, terminalId: pane.terminal_id, workspaceId: pane.workspace_id, tabId: pane.tab_id,
      status: pane.agent_status, agent: pane.agent ?? null, label: pane.agent ?? null, session: pane.agent_session,
      parent_pane_id: pane.parent_pane_id, finish_id: pane.finish_id, finish_epoch: data.finish_epoch,
      target: binding ? { machineId: "local", paneId: pane.pane_id, binding } : null,
      targetRefusal: binding ? null : { code: "unconfirmed", message: "Conversation not confirmed" },
    };
  }));
}

export async function replay(name: string) {
  const { steps } = await loadScenario(name);
  const models: WorldModel[] = [];
  let data: SessionSnapshot | undefined;
  let model = emptyWorld();
  for (const [index, step] of steps.entries()) {
    const at = step.at_ms;
    let ev: OvisEvent;
    if ("roster" in step) {
      data = snapshot(step.roster, index + 1, data);
      const pc = roster(data);
      ev = model.rev === 0 || model.needsSnapshot ? { at, kind: "snapshot", machines: [pc] }
        : { at, kind: "roster", machine: pc };
    } else if ("drop" in step) ev = { at, kind: "drop" };
    else if ("prompt" in step) ev = { at, kind: "prompt", machineId: "local", paneId: step.prompt.pane, pending: step.prompt.question !== null };
    else if ("emit" in step && step.emit.type === "pane-status") ev = { at, kind: "frame", machineId: "local", frame: step.emit };
    else continue; // Send outcomes and transcript notifications are not roster changes.
    model = reduce(model, ev).model;
    models.push(model);
  }
  return models;
}
