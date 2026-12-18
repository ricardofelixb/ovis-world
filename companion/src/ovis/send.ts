import { createHttpTransport, createNativeClient, isOvisError, type HttpTransportOptions, type OvisTransport } from "@ovis/sdk/core";
import type { SessionHandle } from "@ovis/sdk/sessions";
import { requestJson } from "@ovis/sdk/transport";
import type { HealthAuth } from "@ovis/protocol/access";
import type { AgentRecord } from "../model";

export interface Confirmation {
  type: "send.confirmed";
  confirm_id: string;
  agent_key: string;
  target_binding: string;
  text: string;
  speak?: boolean;
}

export async function canDrive(transport: OvisTransport, signal: AbortSignal) {
  const { auth } = await requestJson<{ auth?: HealthAuth }>(transport, "/api/health", { method: "GET", signal });
  return auth?.authenticated === true && auth.role === "drive";
}

export function confirmedSender(config: HttpTransportOptions, owner: AbortSignal) {
  const transport = createHttpTransport(config);
  const consumed = new Set<string>();
  let denied = "";
  let sending = false;

  async function card(agent: AgentRecord, signal: AbortSignal) {
    const pc = createNativeClient({ transport }, agent.machineId);
    const state = await pc.sessions.get(agent.paneId).prompt({ signal });
    const question = state.prompt?.question ?? "";
    const options = state.prompt?.options.map(o => o.label) ?? [];
    const reason = state.prompt ? "Answer in Ovis" : state.restored ? "Not sent: send or discard the held input first."
      : denied || agent.refusal?.message || (!agent.target ? "Conversation not confirmed" : "");
    return { question, options, reason, pending: !!state.prompt };
  }

  async function confirm(msg: Confirmation, current: () => AgentRecord | undefined,
    beforeSend?: (agent: AgentRecord, session: SessionHandle, host: OvisTransport) => Promise<void>) {
    const { confirm_id, agent_key, target_binding, text } = msg;
    if (msg.type !== "send.confirmed" || ![confirm_id, agent_key, target_binding, text].every(s => typeof s === "string" && s.trim())
      || consumed.has(confirm_id)) return;
    consumed.add(confirm_id);
    const result = (outcome: string, message: string) => ({ type: "action.result", confirm_id, outcome, message });
    const changed = () => result("withdrawn", "Session changed. Not sent.");
    const agent = current();
    const valid = (a?: AgentRecord) => a?.key === agent_key && a.freshness === "live" && !a.refusal && !a.parentKey && !a.helper
      && a.capabilities.send && !a.pendingPrompt && a.target?.binding === target_binding && a.target.machineId === a.machineId
      && a.target.paneId === a.paneId && a.terminalId === agent?.terminalId;
    if (!agent || !valid(agent) || owner.aborted) return changed();
    if (denied || sending) return result("refused", denied || "A send is already in progress.");
    sending = true;
    try {
      const signal = AbortSignal.any([owner, AbortSignal.timeout(15000)]);
      const pc = createNativeClient({ transport }, agent.machineId);
      const session = pc.sessions.get(agent.paneId);
      const [drive, roster, panes, state] = await Promise.all([canDrive(transport, signal), pc.sessions.list({ signal }),
        pc.terminals.list({ passive: true, signal }), session.prompt({ signal })]);
      const row = roster.find(r => r.paneId === agent.paneId && r.terminalId === agent.terminalId);
      const pane = panes.find(p => p.pane_id === agent.paneId && p.terminal_id === agent.terminalId);
      if (!pane || pane.parent_pane_id || !row?.target || row.targetRefusal || row.target.machineId !== pc.id
        || row.target.paneId !== agent.paneId || row.target.binding !== target_binding || !valid(current()) || signal.aborted) return changed();
      if (!drive) {
        denied = "Read-only access";
        return result("refused", denied);
      }
      if (state.prompt !== null) return result("refused", "Answer in Ovis");
      if (state.restored) return result("refused", "Not sent: send or discard the held input first.");
      await beforeSend?.(agent, session, transport);
      if (!valid(current()) || signal.aborted) return changed();
      await session.send(text, { target: row.target, signal });
      return result("sent", "Sent");
    } catch (error) {
      if (isOvisError(error)) {
        if (["pending_target_changed", "session_target_unsupported"].includes(error.code)) return changed();
        if (["forbidden", "unauthorized"].includes(error.kind) || error.code === "read_only") denied = error.message;
        if (!["outcome_unknown", "unreachable", "timeout"].includes(error.kind)) return result("refused", error.message);
      }
      return result("unknown", "Outcome unknown, look at the terminal");
    } finally { sending = false; }
  }
  return { confirm, card };
}
