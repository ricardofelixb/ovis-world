import { createHash } from "node:crypto";
import type { Send } from "../ipc/server";
import type { WorldModel } from "../model";
import { clipPreview, lastAnswer, lastPrompt, recentSteps, statusText } from "./screen-text";
import type { HcTerminals } from "./terminal";

export type PreviewRequest = { id: string; agent_key: string };

export function hcPreviews(connection: () => HcTerminals | undefined, send: Send, owner: AbortSignal, world: () => WorldModel) {
  return async ({ id, agent_key }: PreviewRequest) => {
    const base = { type: "desk.preview", id, agent_key, command: "", text: "" };
    const scope = connection();
    const agent = world().agents[agent_key];
    const terminal = agent && scope?.roster.terminalFor(agent);
    if (!scope || !terminal || agent.freshness !== "live" || agent.parentKey || !agent.capabilities.reply_final) return send(base);
    try {
      const screen = await scope.client.call<{ text: string }>("terminal.read", { terminal: terminal.address, lines: 0 },
        AbortSignal.any([owner, AbortSignal.timeout(950)]));
      const current = world().agents[agent_key];
      const live = current && scope.roster.terminalFor(current);
      if (connection()?.client !== scope.client || !live || live.created_ms !== terminal.created_ms || current.freshness !== "live"
        || current.parentKey || current.finish?.id !== agent.finish?.id || current.attention !== agent.attention) return send(base);
      const conversation = createHash("sha256").update(JSON.stringify([agent.machineId, agent.terminalId])).digest("hex");
      const prompt = lastPrompt(screen.text);
      const answer = lastAnswer(screen.text);
      const msg = statusText(live.status?.msg);
      const preview = { ...base, conversation, ...(prompt && { prompt }) };
      if (current.attention === "working") {
        const title = statusText(live.status?.title);
        const steps = [...new Set([title, msg].map(text => clipPreview(text, 80)).filter(Boolean))];
        steps.push(...recentSteps(screen.text).filter(step => !steps.includes(step)).slice(-(3 - steps.length)));
        send({ ...preview, text: clipPreview(msg || answer), work: { steps, since: live.status_ms ?? undefined } });
      } else {
        const text = answer || clipPreview(msg);
        send({ ...preview, text, ...(current.attention === "done" && { final: true }) });
      }
    } catch { if (!owner.aborted) send(base); }
  };
}
