import type { AgentRecord, OvisEvent, WorldModel } from "../model";
import { hireId } from "./hire";
import type { Send } from "./server";

export type DismissRequest = {
  type: "agent.dismiss"; id: string; agent_key: string; machine_id: string; pane_id: string; terminal_id: string;
};
export type DismissStatus = "closed" | "denied" | "unavailable" | "failed" | "unknown";
export type DismissBackend = (signal: AbortSignal, agent: AgentRecord, stillCurrent: () => boolean) => Promise<DismissStatus>;

const fields = new Set(["v", "type", "id", "agent_key", "machine_id", "pane_id", "terminal_id"]);
const nonEmpty = (value: unknown): value is string => typeof value === "string" && value.length > 0;

function liveLead(world: WorldModel, msg: DismissRequest, expected?: AgentRecord): AgentRecord | null {
  const pc = world.machines[msg.machine_id];
  const agent = world.agents[msg.agent_key];
  if (world.needsSnapshot || !pc || pc.freshness !== "live" || pc.state !== "connected" || !pc.drive
    || !agent || agent.freshness !== "live" || agent.helper || agent.parentKey || !agent.agentKind
    || agent.machineId !== msg.machine_id || agent.paneId !== msg.pane_id || agent.terminalId !== msg.terminal_id) return null;
  if (expected && (agent.agentKind !== expected.agentKind || agent.target?.binding !== expected.target?.binding)) return null;
  return agent;
}

export function dismissAgent(backend: DismissBackend | null, send: Send, owner: AbortSignal,
  world: () => WorldModel, publish: (event: OvisEvent) => void) {
  const seen = new Set<string>();
  let busy = false;

  return async (msg: DismissRequest) => {
    const { id } = msg;
    if (!hireId(id) || owner.aborted || seen.has(id)) return;
    // Never evict a replay guard while its authenticated link is alive.
    const unavailable = !backend || busy || seen.size >= 4096;
    if (seen.size < 4096) seen.add(id);
    if (unavailable) return send({ type: "agent.dismiss.result", id, status: "unavailable" });
    if (!Object.keys(msg).every(key => fields.has(key)) || !hireId(msg.machine_id)
      || !nonEmpty(msg.agent_key) || !nonEmpty(msg.pane_id) || !nonEmpty(msg.terminal_id)) {
      return send({ type: "agent.dismiss.result", id, status: "denied" });
    }
    const agent = liveLead(world(), msg);
    if (!agent) return send({ type: "agent.dismiss.result", id, status: "unavailable" });

    busy = true;
    const signal = AbortSignal.any([owner, AbortSignal.timeout(15_000)]);
    const reply = (status: DismissStatus) => { if (!owner.aborted) send({ type: "agent.dismiss.result", id, status }); };
    try {
      const status = await backend(signal, agent, () => !!liveLead(world(), msg, agent));
      if (status === "closed") publish({ kind: "dismiss", at: Math.floor(performance.now()), key: agent.key,
        machineId: agent.machineId, paneId: agent.paneId, terminalId: agent.terminalId });
      reply(status);
    } finally {
      busy = false;
    }
  };
}
