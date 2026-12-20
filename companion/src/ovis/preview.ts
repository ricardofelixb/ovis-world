import { createHmac, randomBytes } from "node:crypto";
import { agentSessionKey } from "@ovis/protocol/live-session";
import { createNativeClient, createOvisClient, type OvisTransport } from "./sdk";
import type { Send } from "../ipc/server";
import { sanitizeSnippet, statusTime, type AgentRecord, type WorldModel } from "../model";
import { sameAgentSession, type ConversationResponse, type SessionSnapshot } from "./protocol";
import type { HttpTransportOptions } from "./sdk";

export interface PreviewRequest { id: string; agent_key: string }

// A terminal key alone survives a new host or session. Give the mirror a
// preview-only comparison token, never a transcript path or session ID.
const salt = randomBytes(32);
export function previewStamp(snapshot: SessionSnapshot, pane: SessionSnapshot["panes"][number]) {
  return createHmac("sha256", salt).update(JSON.stringify([snapshot.herdr_lifetime, snapshot.finish_epoch,
    pane.workspace_id, pane.tab_id, pane.pane_id, pane.terminal_id, pane.agent, pane.parent_pane_id, agentSessionKey(pane.agent_session)])).digest("hex");
}

// Check the entire opening paragraph before clipping so a credential
// crossing the cut can't leave a prefix.
function prose(value: unknown) {
  if (typeof value !== "string" || value.length > 8192) return "";
  const plain = Bun.stripANSI(value).trim().split(/\r?\n[ \t]*\r?\n/, 1)[0]!.split(/\r?\n/)
    .filter(line => !/^(?:[-*] )?(?:https?:\/\/\S+|\[[^\]]+\]\((?:https?:\/\/|\/)[^)]*\))$/.test(line.trim()))
    .join(" ").replace(/[\p{Cc}\p{Cf}]/gu, " ");
  if (/\btool\s+output\b/i.test(plain)) return "";
  if (/^\s*(?:error\b|failed\b|thinking\b|reasoning\b|working\b|finished\b|done|idle)\s*(?:$|[:(…])/i.test(plain)) return "";
  if (/password|passwd|passphrase|secret|credential|token|authorization|bearer|cookie|api[ _-]?key|private[ _-]?key|access[ _-]?key|\botp\b|pin code|mnemonic|recovery code/i.test(plain)
    || /[=@\\/<>$]|```|\d{6}|[\w+.-]{24}|\b(?:sk-|gh[pousr]_|github_pat_|AKIA|xox[baprs]-|eyJ)/i.test(plain)) return "";
  const short = sanitizeSnippet(plain) ?? "";
  return plain.trim().length > 160 && short.length >= 159 ? short.slice(0, 157).replace(/\p{Cs}/gu, "") + "…" : short;
}

// Undefined skips malformed calls and pseudo-cells. An empty label counts
// a call without disclosing an unknown tool or command name.
function action(name: string, input: string) {
  if (typeof name !== "string" || !/^[\w.-]+$/.test(name) || typeof input !== "string") return;
  switch (name.toLowerCase().replace(/^functions\./, "")) {
    case "apply_patch": case "edit": case "write": case "write_file": case "edit_file":
    case "write_to_file": case "replace_file_content": case "multi_replace_file_content": return "Edit file";
    case "web_search": case "websearch": case "search_web": return "Web search";
    case "grep": case "glob": return "Search files";
    case "read": case "read_file": {
      if (input.length > 8192) return;
      try {
        const args = JSON.parse(input);
        if (typeof (args.file_path ?? args.path ?? args.Path ?? args.AbsolutePath) === "string") return "Read file";
      } catch { /* Not a file call. */ }
      return;
    }
    case "bash": case "shell": case "shell_command": case "exec": case "exec_command": case "run_command": break;
    default: return "";
  }
  if (input.length > 8192) return "";
  let command = input.trim();
  if (command.startsWith("{")) {
    try {
      const args = JSON.parse(command);
      command = args.cmd ?? args.command ?? args.CommandLine;
    } catch { return ""; }
  }
  return commandPrefix(command);
}

function commandPrefix(command: unknown) {
  return typeof command === "string" ? /^(?:git (?:diff|status|log|show|add|commit|fetch|pull|push|branch|switch|checkout|merge|rebase)|(?:bun|npm|pnpm|yarn) (?:test|install|build)|cargo (?:build|test|check|fmt)|go (?:build|test)|pytest|rg|ls|make|godot)(?=[ \t]|$)/.exec(command)?.[0] ?? "" : "";
}

function fingerprint(value: unknown) {
  return createHmac("sha256", salt).update(JSON.stringify(value)).digest("hex");
}

function latest(page: ConversationResponse, agent: AgentRecord) {
  const turns = page.turns.slice(-65);
  const prompt = turns.findLastIndex(turn => turn.role === "user");
  if (prompt < 0) return;
  // Answers can cross one prompt boundary. Actions can't. Some readers have
  // no timestamps, so use transcript order unless the clock proves a stale call.
  const previous = turns.slice(0, prompt).findLastIndex(turn => turn.role === "user");
  const start = previous < 0 ? prompt : previous;
  // Bound each exchange separately so a long tool run can't bury the last reply.
  let text = "", command = "", calls = 0, remaining = 64, final = false;
  for (let i = turns.length - 1; i > start && !(text && command); i--) {
    if (i === prompt) {
      if (text) break;
      remaining = 64;
      continue;
    }
    if (!remaining) continue;
    const turn = turns[i]!;
    if (turn.role !== "assistant") return;
    const at = Date.parse(turn.end_ts ?? turn.ts ?? "");
    const stale = agent.attention === "working" && agent.changedAt && at < agent.changedAt;
    for (const part of turn.parts.slice(-remaining).reverse()) {
      remaining--;
      if (!text && part.kind === "text" && !part.failed && (!part.phase || ["commentary", "final_answer"].includes(part.phase))) {
        text = prose(part.text);
        // A desk may look further back. A finish must end with this exact, safe part.
        final = !!text && i === turns.length - 1 && part === turn.parts.at(-1) &&
          (part.phase === undefined || part.phase === "final_answer");
      }
      if (i > prompt && !stale && part.kind === "tool" && !part.error && part.state !== "error") {
        const label = action(part.name, part.input);
        if (label !== undefined) calls++;
        command ||= label ?? "";
      }
    }
  }
  if (!command && calls) command = `${calls} tool call${calls === 1 ? "" : "s"}`;
  return { text, command, final };
}

// The host uses the writer's transcript format, not always the pane's agent kind.
const speechReaderAliases = new Map([["prime-agent", "pi"], ["dsh-tui", "dsh"]]);

// Speech reads the final assistant segment, never a desk snippet or an earlier turn.
function transcriptAnswer(page: ConversationResponse) {
  const last = page.turns.at(-1);
  if (last?.role !== "assistant") return;
  let end = last.parts.length;
  while (end > 0) {
    const part = last.parts[end - 1]!;
    if (part.kind === "thinking" || part.kind === "skill" || (part.kind === "text" && !part.failed && !part.text.trim())) {
      end--;
    } else break;
  }
  const tail = last.parts.slice(0, end);
  if (!tail.length) return;
  const from = tail.findLastIndex(p => p.kind !== "text" || p.failed ||
    (p.phase !== undefined && p.phase !== "final_answer")) + 1;
  const text = tail.slice(from).map(p => p.kind === "text" ? p.text : "").join("\n\n").trimEnd();
  const user = page.turns.findLast(turn => turn.role === "user");
  const prompt = user?.parts.map(part => part.kind === "text" ? part.text : "").join("\n");
  if (text) return { text, id: fingerprint([last.ts, text]), prompt, promptTime: user?.ts, answerTime: last.end_ts ?? last.ts, completedFooter: false };
}

const worked = /^▸ Worked for (?:\d+h )?(?:\d+m )?\d+s(?: • .+)?$/;
// Codex's bottom status row, separate from the answer bullet and its continuations.
const footerClock = "(?:(?:1[0-2]|[1-9]):[0-5]\\d [AP]M|(?:[01]\\d|2[0-3]):[0-5]\\d)";
const turnFooter = new RegExp(`^  Worked for <?\\d+(?:ms|s|m|h)(?: \\d+(?:ms|s|m|h))*(?: • (?:[A-Z][a-z]{2} \\d{1,2}(?:, \\d{4})? at )?${footerClock})?$`);
const promptRow = /^[›»](?: |$)/;
const emptyComposer = /^[›»](?:\s+Ask Codex to do anything)?$/;
const codexInProgressTool = /^• (?:You ran|Running|Calling|Exploring|Searching|Waiting)(?:\s|$)/;
const codexWorking = /^[•◦]\s*(?:Working|Reconnecting(?:\.{3}|…)?(?: waiting for network)?)\s*\([^)]*•\s*esc to interrupt\)/;
const codexPanel = /^• (?:Updated Plan$|(?:Edited|Added|Deleted) .+ \(\+\d+ -\d+\)$|Messages to be submitted after next tool call\b|WAITING$)/;
const codexActivity = /^• (?:(?:Thinking|Reasoning|Working|Editing)(?:$|…|\.\.\.| \([^)]+\)$)|Thought for \d|(?:Error|Failed|Tool output|Tip):)/i;
const codexFolded = /^ {4,}[▸▾⌕] \S/;
const backgroundNotice = /^\s*[1-9]\d* background terminals? running · \/ps to view · \/stop to close$/;
const modelRow = /^\S+(?:[ \t]+\S+){0,3}[ \t]+(?:default|minimal|none|low|medium|high|xhigh|max|ultra)(?:[ \t]+[Ff]ast)?[ \t]*·/;
const statusFooter = new RegExp(`${modelRow.source}|^(?:\\d+% context left\\b|⚠\\s*\\d+\\s*warnings?\\b|(?:←[^·]*·\\s*)?\\?\\s*for shortcuts\\b|[/\\\\]|[A-Za-z]:\\\\)`);
const usageLimit = new RegExp(`^⚠(?:(?:5h|daily|weekly|monthly|annual|usage|secondaryusage)|monthlyspend)(?:limit:(?:only)?(?:<1|100|\\d{1,2})%left(?:·resetsat${footerClock.replace(" ", "")}(?:on\\d{1,2}[A-Z][a-z]{2})?)?(?:·/status)?|(?:<1|100|\\d{1,2})%left)$`, "u");
const usageHeadsUp = /^⚠Headsup,youhavelessthan(?:100|\d{1,2})%ofyour(?:5h|daily|weekly|monthly|annual|usage|secondaryusage)limitleft\.(?:Run\/statusforabreakdown\.)?$/u;

// The composer and its footer are outside the answer even when a draft is present.
function codexBody(lines: string[]) {
  const composer = lines.findLastIndex(line => promptRow.test(line));
  if (composer < 3) return;
  const top = lines[composer - 1];
  const bordered = !!top && /^─+$/.test(top) && lines[composer + 1] === top;
  const footer = lines.slice(composer + (bordered ? 2 : 1)).filter(Boolean);
  const bodyEnd = bordered ? composer - 1 : composer;
  if (bodyEnd < 2 || lines[bodyEnd - 1] || footer.length < 1 || footer.length > 2 ||
      footer.some(line => !/^  [^\s•›»▸└│├]/.test(line))) return;
  return { body: lines.slice(0, bodyEnd), composer: lines[composer]!, footer };
}

function stripCodexNotices(body: string[]): number {
  const rows = body.map((line, at) => ({ line, at })).filter(row => row.line);
  let end = rows.length - 1;
  const seen = new Set<string>();
  while (end >= 0 && seen.size < 3) {
    const trimmed = rows[end]!.line.trim();
    if (backgroundNotice.test(trimmed) && !seen.has("background")) {
      seen.add("background");
      end--;
      continue;
    }
    let start = end, compact = trimmed.replace(/\s/gu, "");
    while (start > 0 && !compact.startsWith("⚠") && compact.length < 82) {
      compact = rows[--start]!.line.replace(/\s/gu, "") + compact;
    }
    const kind = compact.length <= 82 ? (usageLimit.test(compact) ? "limit" : usageHeadsUp.test(compact) ? "heads-up" : "") : "";
    if (!kind || seen.has(kind)) break;
    seen.add(kind);
    end = start - 1;
  }
  return end >= 0 ? rows[end]!.at + 1 : 0;
}

function visibleAnswer(value: string) {
  const parsed = codexBody(value.split(/\r?\n/).map(line => line.trimEnd()));
  if (!parsed) return;
  const { body, composer, footer } = parsed;
  let end = stripCodexNotices(body);
  if (end < 1) return;
  const tail = body[end - 1]!;
  const footed = end >= 3 && body[end - 2] === "" && turnFooter.test(tail);
  const completedFooter = footed && !!body[end - 3] && emptyComposer.test(composer) && footer.every(row => statusFooter.test(row.trim()));
  if (footed) end--;
  // Walk backwards from the end of the turn to the last bulleted answer block.
  let first = end - 1;
  while (first > 0 && /^(?:\s|$)/.test(body[first]!)) first--;
  const title = body[first];
  if (!title?.startsWith("• ") || (first > 0 && body[first - 1] !== "")) return;
  if (codexWorking.test(title) || codexPanel.test(title) || codexActivity.test(title) ||
      (!footed && codexInProgressTool.test(title))) return;
  if (turnFooter.test(`  ${title.slice(2)}`) && !footed) return;
  const lines = [title.slice(2)];
  for (let i = first + 1; i < end; i++) {
    const line = body[i]!;
    if (line && (!line.startsWith("  ") || /^\s+[└│├↳]/.test(line) || codexFolded.test(line) ||
        (!body[i - 1] && turnFooter.test(line)))) return;
    lines.push(line.slice(2));
  }
  while (lines.at(-1) === "") lines.pop();
  const text = lines.join("\n");
  const user = body.findLastIndex((line, index) => index < first && promptRow.test(line));
  let prompt: string | undefined;
  if (user >= 0) {
    const promptLines = [body[user]!.slice(2)];
    for (let j = user + 1; j < first && body[j]?.startsWith("  "); j++) promptLines.push(body[j]!.slice(2));
    prompt = promptLines.join("\n");
  }
  if (text) return { text, id: fingerprint([prompt ?? "", text]), prompt, promptTime: undefined, answerTime: undefined, completedFooter };
}

// Parse only the last complete Codex exchange above the composer. No
// reverse search for plausible prose in a clipped or unfamiliar layout.
function visibleCodex(value: string, working: boolean) {
  if (typeof value !== "string" || value.length > 65536 || /[^\P{Cc}\n\r]|\p{Cf}/u.test(value)) return;
  const lines = value.replace(/\r\n/g, "\n").replace(/\n$/, "").split("\n").map(line => line.trimEnd());
  if (lines.length > 120 || lines.some(line => line.includes("\r"))) return;
  const body = codexBody(lines)?.body;
  if (!body) return;
  const prompt = body.findLastIndex(line => /^›(?: |$)/.test(line));
  if (prompt < 0 || !/^› \S/.test(body[prompt]!)) return;
  let i = prompt + 1;
  while (/^  \S/.test(body[i] ?? "")) i++;
  if (body[i] !== "") return;
  let text = "", command = "", progress = false, final = false;
  while (i < body.length) {
    const line = body[i++]!;
    if (!line) continue;
    if (progress) return;
    final = false;
    // Trailing status segments after the parenthesis are never read.
    if (/^• Working \([^)]+\)(?: |$)/.test(line)) {
      progress = true;
      if (body[i]?.startsWith("  └ ")) i++;
      continue;
    }
    // The idle divider between a turn's work and its final answer.
    if (worked.test(line)) continue;
    const activity = groupLabel(line);
    if (activity === undefined) return;
    if (activity) {
      command = activity;
      continue;
    }
    if (!/^• \S/.test(line) || /^• (?:Ran|Running|Explored|Exploring|Edited|Editing|Searched|Searching|Called|Calling|Waited|Waiting|Thinking|Thought|Worked|Working|Error|Failed)\b/i.test(line)) return;
    const message = [line.slice(2)];
    while (/^  \S/.test(body[i] ?? "")) {
      if (/^  [└│├▸•›]/.test(body[i]!)) return;
      message.push(body[i++]!.slice(2));
    }
    const opening = message.join("\n");
    while (body[i] === "" || /^  \S/.test(body[i] ?? "")) {
      if (/^  [└│├▸•›]/.test(body[i]!)) return;
      i++;
    }
    const answer = prose(opening);
    final = !!answer;
    text = answer || text;
  }
  if (working === progress) return { text, command, final };
}

// "" for a line that isn't a tool group, undefined for a malformed one.
function groupLabel(line: string) {
  if (!line.startsWith("    ▸ ")) return "";
  const plural = (count: number, noun: string) => `${count} ${noun}${count === 1 ? "" : "s"}`;
  const group = /^    ▸ (\d+) tool calls? · (?:Ran|Running) (.+)$/.exec(line);
  if (group) return valid(group[1]) ? commandPrefix(group[2]) || plural(Number(group[1]), "tool call") : undefined;
  // A Viewed group can name a private file. Keep only the count.
  const viewed = /^    ▸ (\d+) tool calls? · Viewed \S.*$/.exec(line);
  if (viewed) return valid(viewed[1]) ? plural(Number(viewed[1]), "tool call") : undefined;
  const commands = /^    ▸ Ran (\d+) commands?$/.exec(line);
  if (commands) return valid(commands[1]) ? plural(Number(commands[1]), "command") : undefined;
  const one = /^    ▸ (?:Ran|Running) (\S.*)$/.exec(line);
  if (one && !/^\d/.test(one[1]!)) return commandPrefix(one[1]) || "1 tool call";
}

function valid(count: string | undefined) {
  return /^[1-9]\d{0,3}$/.test(count ?? "");
}

export function deskPreviews(config: HttpTransportOptions, send: Send, owner: AbortSignal, world: () => WorldModel) {
  const client = createOvisClient({ ...config, fapMode: "read" });
  owner.addEventListener("abort", () => void client.close(), { once: true });
  const pending = new Set<string>();
  const starts: number[] = [];
  return async ({ id, agent_key }: PreviewRequest) => {
    if (owner.aborted || typeof id !== "string" || !/^[A-Za-z0-9_.:-]{1,128}$/.test(id) || typeof agent_key !== "string") return;
    const agent = world().agents[agent_key];
    if (world().needsSnapshot || !agent?.previewStamp || agent.refusal || agent.freshness !== "live" || agent.helper || agent.parentKey ||
        !agent.capabilities.reply_final || pending.has(agent_key) || pending.size >= 2) return;
    const now = performance.now();
    while (starts.length && starts[0]! <= now - 2000) starts.shift();
    if (starts.length >= 2) return;
    starts.push(now);
    pending.add(agent_key);
    const signal = AbortSignal.any([owner, AbortSignal.timeout(1800)]);
    try {
      const result = await verifiedPreview(client, world, agent, signal);
      if (!result) return;
      const { conversation, preview } = result;
      send({ type: "desk.preview", id, agent_key, ...(conversation && { conversation }),
        ...(agent.attention === "done" && preview?.final && { final: true }),
        text: preview?.text ?? "", command: preview?.command ?? "" });
    } finally { pending.delete(agent_key); }
  };
}

// The roster verifies bindings/refusals; only the passive snapshot also
// names the foreground process, host lifetime and terminal turn.
export async function verifiedOccupant(transport: OvisTransport, agent: AgentRecord, signal: AbortSignal,
  check: "mirror" | "fresh-revision" | "submit" = "mirror") {
  const { machineId, paneId, terminalId, workspaceId, agentKind, target } = agent;
  // sessions.list reads the passive snapshot with targets. Keep its response
  // local to this one check: the post-read check must always hit the host again.
  let passive: ReturnType<Response["clone"]> | undefined;
  const pc = createNativeClient({ transport: {
    ...transport,
    async fetch(path, init) {
      const response = await transport.fetch(path, init);
      if (response.ok) passive = response.clone();
      return response;
    },
  } }, machineId);
  const sessions = await pc.sessions.list({ signal });
  if (!passive) return;
  const { snapshot } = await passive.json() as { snapshot: SessionSnapshot };
  const rows = sessions.filter(r => r.paneId === paneId);
  const panes = snapshot.panes.filter(p => p.pane_id === paneId);
  const row = rows[0], pane = panes[0];
  if (rows.length !== 1 || panes.length !== 1 || !row || !pane || row.targetRefusal || !!pane.parent_pane_id !== !!agent.helper ||
      pane.turn_failed || pane.restore_error || (pane.agent_session && pane.agent_session.agent !== agentKind) ||
      !terminalId?.trim() || !workspaceId?.trim() || !row.tabId?.trim() || row.tabId !== pane.tab_id ||
      row.terminalId !== terminalId || pane.terminal_id !== terminalId || row.workspaceId !== workspaceId || pane.workspace_id !== workspaceId ||
      row.agent !== agentKind || pane.agent !== agentKind || row.target?.binding !== target?.binding ||
      !sameAgentSession(row.session, pane.agent_session) || previewStamp(snapshot, pane) !== agent.previewStamp ||
      row.status !== pane.agent_status) return;
  if (check === "submit") return pane;
  if ((row.status !== agent.attention && !(agent.finishSeen && row.status === "done")) ||
      statusTime(row.status, pane) !== agent.changedAt || (agent.finish && agent.finish.id !== pane.finish_id) ||
      (check === "mirror" && agent.previewRevision !== undefined && agent.previewRevision !== pane.revision)) return;
  return pane;
}

export async function verifiedPreview(client: ReturnType<typeof createOvisClient>, world: () => WorldModel,
  agent: AgentRecord, signal: AbortSignal, purpose: "desk" | "speech" | "talk" = "desk", confirmingVisible = false) {
    const { key: agent_key, machineId, paneId, workspaceId, agentKind, target } = agent;
    const pc = client.machine(machineId);
    // A repaint need not reach the mirror before a speech read ends. Match
    // visible reads to the fresh revision and check again after reading.
    const speech = purpose !== "desk";
    const occupant = () => verifiedOccupant(client.transport, agent, signal, speech ? "fresh-revision" : "mirror");
    const sameOccupant = (live?: AgentRecord) => !!live && live.freshness === "live" && !live.refusal &&
      live.machineId === machineId && live.workspaceId === workspaceId && live.paneId === paneId &&
      live.terminalId === agent.terminalId && live.agentKind === agentKind &&
      live.target?.binding === target?.binding && live.previewStamp === agent.previewStamp;
    const current = () => !signal.aborted && !world().needsSnapshot && (speech
      ? sameOccupant(world().agents[agent_key]) && world().agents[agent_key]!.capabilities.speak
      : Bun.deepEquals(world().agents[agent_key], agent));
    try {
      const before = await occupant();
      if (!before || !current()) return;
      const session = pc.sessions.get(paneId);
      const reader = speech && agentKind ? speechReaderAliases.get(agentKind) ?? agentKind : agentKind;
      const canReadVisible = agentKind === "codex" && ["working", "idle", "done"].includes(agent.attention) &&
        Number.isSafeInteger(before.revision) && before.revision >= 0 && !before.scroll?.offset_from_bottom &&
        before.state_labels?.["ovis.view"] !== "work" && (target || !before.agent_session) &&
        (speech || agent.previewRevision !== undefined || agent.changedAt || agent.finish);
      const readVisible = () => session.terminal.read({ source: "visible", format: "text", lines: speech ? undefined : 120, signal });
      const history = session.read({ prompts: speech ? 1 : 2, signal });
      // Only overlap a repeat of an unbound speech fallback. The current
      // history response still decides whether we can use the screen at all.
      const pending = speech && confirmingVisible && !target && canReadVisible ? readVisible().catch(() => undefined) : undefined;
      const page = await history;
      const receivedAt = performance.now();
      if (page.recovery || !Array.isArray(page.turns)) return;
      const notFound = page.source === "scrollback" && page.unavailable === "not_found" &&
        page.history_id === undefined && !page.turns.length;
      let preview, conversation, transcript, answer, awaitingHistory = false, visible = false;
      if (page.source === `${reader}-transcript` && !page.unavailable) {
        // A terminal can outlive its transcript, even with no session in the roster.
        if (page.history_id !== undefined) {
          if (!page.history_id.trim()) return;
          conversation = createHmac("sha256", salt).update(JSON.stringify([agent.previewStamp, page.history_id])).digest("hex");
          transcript = createHmac("sha256", salt)
            .update(JSON.stringify([machineId, workspaceId, paneId, agent.terminalId, agentKind, page.history_id])).digest("hex");
        } else if (!target && (!speech || page.turns.length)) return;
        if (speech) {
          awaitingHistory = !page.turns.length && (page.history_id === undefined || page.history_id.startsWith("unwritten:"));
          if (agent.attention === "working" || (page.activity !== "thinking" && page.activity !== "working")) answer = transcriptAnswer(page);
        } else preview = latest(page, agent);
      } else if (agentKind === "codex" && page.source === "scrollback" && page.history_id === undefined && !page.turns.length &&
          (page.unavailable === "not_found" || page.unavailable === "no_reader")) {
        if (!canReadVisible || !current()) return;
        const read = await (pending ?? readVisible());
        if (!read || read.pane_id !== paneId || read.workspace_id !== workspaceId || read.tab_id !== before.tab_id || read.revision !== before.revision ||
            read.source !== "visible" || read.format !== "text" || read.truncated !== false) return;
        visible = true;
        if (speech) answer = visibleAnswer(read.text);
        else preview = visibleCodex(read.text, agent.attention === "working");
      } else if (speech && notFound) awaitingHistory = true;
      else return;
      const after = await occupant();
      if (!current() || !after || after.agent_status !== before.agent_status ||
          after.finish_id !== before.finish_id || after.turn_failed !== before.turn_failed) return;
      if (visible && (after.revision !== before.revision || !Bun.deepEquals(after.core_status_time, before.core_status_time) ||
          !Bun.deepEquals(after.scroll?.offset_from_bottom, before.scroll?.offset_from_bottom))) return;
      return { conversation, transcript, preview, answer, visible, awaitingHistory, receivedAt, serverTime: page.server_time };
    } catch { /* Never refresh the desk on a failed read. */ }
}
