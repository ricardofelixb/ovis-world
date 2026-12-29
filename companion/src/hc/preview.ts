import { createHash } from "node:crypto";
import type { Send } from "../ipc/server";
import type { WorldModel } from "../model";
import { clipPreview, lastAnswer, statusText } from "./screen-text";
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
      if (current.attention === "working") {
        const step = (statusText(live.status?.title) || statusText(live.status?.msg)).slice(0, 80).replace(/\p{Cs}/gu, "");
        send({ ...base, conversation, work: { steps: step ? [step] : [] } });
      } else {
        const text = lastAnswer(screen.text) || clipPreview(statusText(live.status?.msg));
        send({ ...base, conversation, text, ...(current.attention === "done" && { final: true }) });
      }
    } catch { if (!owner.aborted) send(base); }
  };
}
