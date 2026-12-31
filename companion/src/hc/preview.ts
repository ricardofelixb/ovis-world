import { createHash } from "node:crypto";
import type { Send } from "../ipc/server";
import type { WorldModel } from "../model";
import { clipPreview, lastAnswer, lastPrompt, recentSteps, screenProse } from "./screen-text";
import type { HcTerminals } from "./terminal";
import { readTranscript } from "./transcript";

export type PreviewRequest = { id: string; agent_key: string };

export function hcPreviews(connection: () => HcTerminals | undefined, send: Send, owner: AbortSignal, world: () => WorldModel) {
  return async ({ id, agent_key }: PreviewRequest) => {
    const base = { type: "desk.preview", id, agent_key, command: "", text: "" };
    const scope = connection();
    const agent = world().agents[agent_key];
    const terminal = agent && scope?.roster.terminalFor(agent);
    if (!scope || !terminal || agent.freshness !== "live" || agent.parentKey || !agent.capabilities.reply_final) return send(base);
    const blank = () => { if (!owner.aborted) send(base); };
    const working = agent.attention === "working";
    const current = () => {
      if (owner.aborted || connection()?.client !== scope.client) return;
      const liveAgent = world().agents[agent_key];
      if (liveAgent?.freshness !== "live" || liveAgent.parentKey || !liveAgent.capabilities.reply_final
        || liveAgent.terminalId !== agent.terminalId || liveAgent.previewStamp !== agent.previewStamp
        || liveAgent.finish?.id !== agent.finish?.id || liveAgent.attention !== agent.attention) return;
      const live = scope.roster.terminalFor(liveAgent);
      if (live?.address === terminal.address && live.created_ms === terminal.created_ms && live.turn === terminal.turn) return live;
    };
    try {
      const machine = scope.roster.hireMachine(agent.machineId);
      let data = machine && await readTranscript(scope.client, machine.on, terminal, agent.agentKind ?? "", working, owner);
      let live = current();
      if (!live) return blank();
      if (!data) {
        const screen = await scope.client.call<{ text: string }>("terminal.read", { terminal: terminal.address, lines: 0 },
          AbortSignal.any([owner, AbortSignal.timeout(950)]));
        live = current();
        if (!live) return blank();
        const msg = screenProse(live.status?.msg);
        const answer = lastAnswer(screen.text);
        data = { prompt: lastPrompt(screen.text), command: "", text: working ? msg || answer : answer || msg };
        if (working) {
          const title = screenProse(live.status?.title);
          const steps = [...new Set([title, msg].map(text => clipPreview(text, 80)).filter(Boolean))];
          steps.push(...recentSteps(screen.text).filter(step => !steps.includes(step)).slice(-(3 - steps.length)));
          data.work = { steps, since: live.status_ms ?? undefined };
        }
      }
      const { prompt, text, command, work } = data;
      const conversation = createHash("sha256").update(JSON.stringify([agent.machineId, agent.terminalId])).digest("hex");
      send({ ...base, conversation, ...(prompt && { prompt }), text, command,
        ...(work && { work }), ...(agent.attention === "done" && { final: true }) });
    } catch { blank(); }
  };
}
