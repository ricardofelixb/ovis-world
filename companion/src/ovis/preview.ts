import { createOvisClient } from "@ovis/sdk/index";
import { readSnapshot } from "@ovis/sdk/transport";
import type { Send } from "../ipc/server";
import { sanitizeSnippet, type AgentRecord, type WorldModel } from "../model";
import { sameAgentSession, type ConversationResponse } from "./protocol";
import type { HttpTransportOptions } from "./sdk";

export interface PreviewRequest { id: string; agent_key: string }

// Only plain prose. Reject the whole part, not just a matching substring (and
// check before clipping so a credential crossing the cut can't leave a prefix).
function prose(value: unknown) {
  if (typeof value !== "string" || value.length > 8192) return "";
  // A final answer often ends with a link on a line of its own. Discard
  // that line, not arbitrary fragments of sentences or credentials.
  const plain = Bun.stripANSI(value).split(/\r?\n/)
    .filter(line => !/^(?:[-*] )?(?:https?:\/\/\S+|\[[^\]]+\]\((?:https?:\/\/|\/)[^)]*\))$/.test(line.trim()))
    .join(" ").replace(/[\p{Cc}\p{Cf}]/gu, " ");
  if (/^\s*(?:error\b|failed\b|thinking\b|reasoning\b|working\b|finished\b|done|idle)\s*(?:$|[:(…])/i.test(plain)) return "";
  if (/password|passwd|passphrase|secret|credential|token|authorization|bearer|cookie|api[ _-]?key|private[ _-]?key|access[ _-]?key|\botp\b|pin code|mnemonic|recovery code/i.test(plain)
    || /[=@\\/<>$]|```|\d{6}|[\w+.-]{24}|\b(?:sk-|gh[pousr]_|github_pat_|AKIA|xox[baprs]-|eyJ)/i.test(plain)) return "";
  const short = sanitizeSnippet(plain) ?? "";
  return plain.trim().length > 160 && short.length >= 159 ? short.slice(0, 157).replace(/\p{Cs}/gu, "") + "…" : short;
}

// Never forward input, summary, output or even a free-form program name.
function action(name: string, input: string) {
  if (typeof name !== "string" || typeof input !== "string" || input.length > 8192) return "";
  switch (name.toLowerCase().replace(/^functions\./, "")) {
    case "apply_patch": case "edit": case "write": return "Edit file";
    case "web_search": case "websearch": return "Web search";
    case "grep": case "glob": return "Search files";
    case "read": case "read_file": {
      try {
        const args = JSON.parse(input);
        return typeof (args.file_path ?? args.path) === "string" ? "Read file" : "";
      } catch { return ""; }
    }
    case "bash": case "shell": case "shell_command": case "exec": case "exec_command": break;
    default: return "";
  }
  let command = input.trim();
  if (command.startsWith("{")) {
    try {
      const args = JSON.parse(command);
      command = args.cmd ?? args.command;
    } catch { return ""; }
  }
  return typeof command === "string" ? /^(?:git (?:diff|status|log|show|add|commit|fetch|pull|push|branch|switch|checkout|merge|rebase)|(?:bun|npm|pnpm|yarn) (?:test|install|build)|cargo (?:build|test|check|fmt)|go (?:build|test)|pytest|rg|ls|make|godot)(?=[ \t]|$)/.exec(command)?.[0] ?? "" : "";
}

function latest(page: ConversationResponse, agent: AgentRecord) {
  if (page.unavailable || page.source !== `${agent.agentKind}-transcript`) return;
  const turns = page.turns.slice(-65);
  const prompt = turns.findLastIndex(turn => turn.role === "user");
  if (prompt < 0) return;
  // Several assistant records can answer one prompt. Search backwards for
  // each field independently; a filtered part is not a new update.
  let text = "", command = "", remaining = 64;
  for (let i = turns.length - 1; i > prompt && remaining && !(text && command); i--) {
    const turn = turns[i]!;
    if (turn.role !== "assistant") return;
    const at = Date.parse(turn.end_ts ?? turn.ts ?? "");
    if (agent.attention === "working" && agent.changedAt && !(at >= agent.changedAt)) break;
    for (const part of turn.parts.slice(-remaining).reverse()) {
      remaining--;
      if (part.kind === "text" && !part.failed && (!part.phase || ["commentary", "final_answer"].includes(part.phase))) text ||= prose(part.text);
      if (part.kind === "tool" && !part.error && part.state !== "error") command ||= action(part.name, part.input);
    }
  }
  return { text, command };
}

export function deskPreviews(config: HttpTransportOptions, send: Send, owner: AbortSignal, world: () => WorldModel) {
  const client = createOvisClient({ ...config, fapMode: "read" });
  owner.addEventListener("abort", () => void client.close(), { once: true });
  const pending = new Set<string>();
  const starts: number[] = [];
  return async ({ id, agent_key }: PreviewRequest) => {
    if (owner.aborted || typeof id !== "string" || !/^[A-Za-z0-9_.:-]{1,128}$/.test(id) || typeof agent_key !== "string") return;
    const agent = world().agents[agent_key];
    if (world().needsSnapshot || !agent?.target || agent.freshness !== "live" || agent.helper || agent.parentKey ||
        !agent.capabilities.reply_final || pending.has(agent_key) || pending.size >= 2) return;
    const now = performance.now();
    while (starts.length && starts[0]! <= now - 2000) starts.shift();
    if (starts.length >= 2) return;
    starts.push(now);
    pending.add(agent_key);
    const signal = AbortSignal.any([owner, AbortSignal.timeout(1800)]);
    const { machineId, paneId, terminalId, workspaceId, agentKind, target } = agent;
    const pc = client.machine(machineId);
    // session.read follows a pane, not a binding. Bracket it with independent
    // passive checks, including for confirmed sessions without a public ID.
    async function occupant() {
      const row = (await pc.sessions.list({ signal })).find(r => r.paneId === paneId);
      return row && row.target?.binding === target.binding && row.terminalId === terminalId &&
        row.workspaceId === workspaceId && row.agent === agentKind ? row : undefined;
    }
    try {
      const before = await occupant();
      if (!before) return;
      const page = await pc.sessions.get(agent.paneId).read({ prompts: 1, signal }).catch(() => undefined);
      const preview = page && latest(page, agent);
      let text = preview?.text ?? "";
      if (!text && agent.attention === "blocked") {
        const snapshot = await readSnapshot(client.transport, agent.machineId, { passive: true, signal });
        const pane = snapshot.panes.find(p => p.pane_id === agent.paneId);
        if (pane?.terminal_id === agent.terminalId && pane.agent_status === "blocked" && pane.agent === before.agent &&
            pane.workspace_id === before.workspaceId && sameAgentSession(pane.agent_session, before.session)) text = prose(pane.agent_message);
      }
      if (!text && ["working", "blocked"].includes(agent.attention)) text = prose(agent.plan?.current);
      const after = await occupant();
      if (signal.aborted || !after || after.status !== before.status || !sameAgentSession(before.session, after.session) ||
          world().needsSnapshot || world().agents[agent_key] !== agent) return;
      send({ type: "desk.preview", id, agent_key, text, command: preview?.command ?? "" });
    } catch { /* Leave the screen blank on timeout, missing reader or ambiguous identity. */ }
    finally { pending.delete(agent_key); }
  };
}
