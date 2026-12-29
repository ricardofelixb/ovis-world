import type { DismissBackend, DismissStatus } from "../ipc/dismiss";
import { drivenHere, sameAgentSession, type MachineRoster } from "./protocol";
import { createHttpTransport, createNativeClient, isOvisError, requestJson, type HttpTransportOptions } from "./sdk";
import { canDrive } from "./send";

function closeErrorStatus(error: unknown): DismissStatus {
  if (!isOvisError(error)) return "unknown";
  if (error.kind === "forbidden" || error.kind === "unauthorized") return "denied";
  if (error.kind === "not_found" || error.details?.status === 410) return "unavailable";
  if (error.kind === "timeout" || error.kind === "unreachable" || error.kind === "outcome_unknown") return "unknown";
  return "failed";
}

export function ovisDismiss(config: HttpTransportOptions): DismissBackend {
  const transport = createHttpTransport(config);
  return async (signal, agent, stillCurrent) => {
    const { machineId, paneId, terminalId } = agent;
    const pc = createNativeClient({ transport }, machineId);
    let verified;
    try {
      verified = await Promise.all([
        canDrive(transport, signal),
        requestJson<MachineRoster>(transport, "/api/machines", { method: "GET", signal }),
        pc.sessions.list({ signal }),
        pc.terminals.list({ passive: true, signal }),
      ]);
    } catch (error) {
      const denied = isOvisError(error) && (error.kind === "unauthorized" || error.kind === "forbidden");
      return denied ? "denied" : "unavailable";
    }
    const [drive, roster, rows, panes] = verified;
    if (!drive) return "denied";
    const machine = roster.machines.find(m => m.id === machineId);
    const row = rows.find(r => r.paneId === paneId);
    const pane = panes.find(p => p.pane_id === paneId);
    if (signal.aborted || !machine || !machine.enabled || machine.state !== "connected" || !drivenHere(machine)
      || !pane || pane.parent_pane_id || !row || row.agent !== agent.agentKind || pane.agent !== row.agent
      || row.terminalId !== terminalId || pane.terminal_id !== terminalId
      || !sameAgentSession(row.session, pane.agent_session) || row.target?.binding !== agent.target?.binding
      || (row.target && (row.target.machineId !== machineId || row.target.paneId !== paneId)) || !stillCurrent()) {
      return "unavailable";
    }
    // From dispatch onward a lost reply may mean the pane already closed. Never retry.
    try { await pc.terminals.get(paneId).close({ signal }); }
    catch (error) { return closeErrorStatus(error); }
    return "closed";
  };
}
