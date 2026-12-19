import type { AgentRecord, OvisEvent, WorldModel } from "../model";
import { hireId } from "../ovis/hire";
import { drivenHere, sameAgentSession, type MachineRoster } from "../ovis/protocol";
import { createHttpTransport, createNativeClient, isOvisError, requestJson, type HttpTransportOptions } from "../ovis/sdk";
import { canDrive } from "../ovis/send";
import type { Send } from "./server";

export type DismissRequest = {
  type: "agent.dismiss";
  id: string;
  agent_key: string;
  machine_id: string;
  pane_id: string;
  terminal_id: string;
};

type DismissStatus = "closed" | "denied" | "unavailable" | "failed" | "unknown";

const fields = new Set(["v", "type", "id", "agent_key", "machine_id", "pane_id", "terminal_id"]);
const nonEmpty = (value: unknown): value is string => typeof value === "string" && value.length > 0;

function liveLead(world: WorldModel, msg: DismissRequest, expected?: AgentRecord): AgentRecord | null {
  const pc = world.machines[msg.machine_id];
  const agent = world.agents[msg.agent_key];
  if (world.needsSnapshot || !pc || pc.freshness !== "live" || pc.state !== "connected" || !pc.drive
    || !agent || agent.freshness !== "live" || agent.helper || agent.parentKey || !agent.agentKind
    || agent.machineId !== msg.machine_id || agent.paneId !== msg.pane_id || agent.terminalId !== msg.terminal_id) {
    return null;
  }
  if (expected && (agent.agentKind !== expected.agentKind || agent.target?.binding !== expected.target?.binding)) {
    return null;
  }
  return agent;
}

function closeErrorStatus(error: unknown): DismissStatus {
  if (!isOvisError(error)) return "unknown";
  if (error.kind === "forbidden" || error.kind === "unauthorized") return "denied";
  if (error.kind === "not_found" || error.details?.status === 410) return "unavailable";
  if (error.kind === "timeout" || error.kind === "unreachable" || error.kind === "outcome_unknown") return "unknown";
  return "failed";
}

export function dismissAgent(
  config: HttpTransportOptions | null,
  send: Send,
  owner: AbortSignal,
  world: () => WorldModel,
  publish: (event: OvisEvent) => void,
) {
  const transport = config && createHttpTransport(config);
  const seen = new Set<string>();
  let busy = false;

  return async (msg: DismissRequest) => {
    const { id } = msg;
    if (!hireId(id) || owner.aborted || seen.has(id)) return;
    // Never evict a replay guard while its authenticated link is alive.
    const unavailable = !transport || busy || seen.size >= 4096;
    if (seen.size < 4096) seen.add(id);
    if (unavailable) {
      send({ type: "agent.dismiss.result", id, status: "unavailable" });
      return;
    }
    if (!Object.keys(msg).every(key => fields.has(key)) || !hireId(msg.machine_id)
      || !nonEmpty(msg.agent_key) || !nonEmpty(msg.pane_id) || !nonEmpty(msg.terminal_id)) {
      send({ type: "agent.dismiss.result", id, status: "denied" });
      return;
    }
    const agent = liveLead(world(), msg);
    if (!agent) {
      send({ type: "agent.dismiss.result", id, status: "unavailable" });
      return;
    }

    busy = true;
    const signal = AbortSignal.any([owner, AbortSignal.timeout(15_000)]);
    const reply = (status: DismissStatus) => {
      if (!owner.aborted) send({ type: "agent.dismiss.result", id, status });
    };
    try {
      const pc = createNativeClient({ transport }, msg.machine_id);
      let drive: boolean;
      let machines: MachineRoster["machines"];
      let rows: Awaited<ReturnType<typeof pc.sessions.list>>;
      let panes: Awaited<ReturnType<typeof pc.terminals.list>>;
      try {
        const [can, roster, sessionRows, terminalPanes] = await Promise.all([
          canDrive(transport, signal),
          requestJson<MachineRoster>(transport, "/api/machines", { method: "GET", signal }),
          pc.sessions.list({ signal }),
          pc.terminals.list({ passive: true, signal }),
        ]);
        drive = can;
        machines = roster.machines;
        rows = sessionRows;
        panes = terminalPanes;
      } catch (error) {
        const denied = isOvisError(error) && (error.kind === "unauthorized" || error.kind === "forbidden");
        reply(denied ? "denied" : "unavailable");
        return;
      }
      if (!drive) {
        reply("denied");
        return;
      }
      const machine = machines.find(m => m.id === msg.machine_id);
      const row = rows.find(r => r.paneId === msg.pane_id);
      const pane = panes.find(p => p.pane_id === msg.pane_id);
      if (signal.aborted || !machine || !machine.enabled || machine.state !== "connected" || !drivenHere(machine)
        || !pane || pane.parent_pane_id || !row || row.agent !== agent.agentKind || pane.agent !== row.agent
        || row.terminalId !== msg.terminal_id || pane.terminal_id !== msg.terminal_id
        || !sameAgentSession(row.session, pane.agent_session) || row.target?.binding !== agent.target?.binding
        || (row.target && (row.target.machineId !== msg.machine_id || row.target.paneId !== msg.pane_id))
        || !liveLead(world(), msg, agent)) {
        reply("unavailable");
        return;
      }

      // From dispatch onward a lost reply may mean the pane already closed. Never retry.
      try {
        await pc.terminals.get(msg.pane_id).close({ signal });
      } catch (error) {
        reply(closeErrorStatus(error));
        return;
      }
      publish({
        kind: "dismiss",
        at: Math.floor(performance.now()),
        key: msg.agent_key,
        machineId: msg.machine_id,
        paneId: msg.pane_id,
        terminalId: msg.terminal_id,
      });
      reply("closed");
    } finally {
      busy = false;
    }
  };
}
