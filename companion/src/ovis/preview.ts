import { createHmac, randomBytes } from "node:crypto";
import { agentSessionKey } from "@ovis/protocol/live-session";
import { conversationUrl, createNativeClient, createOvisClient, readConversation, type HttpTransportOptions, type OvisTransport } from "./sdk";
import type { Send } from "../ipc/server";
import { sanitizeText, statusTime, type AgentRecord, type WorldModel } from "../model";
import { cutText, sameAgentSession, type ConversationResponse, type ConversationTurn, type SessionSnapshot } from "./protocol";
import { describeCommand, describeStep } from "./steps";
import { deskRefusal } from "./world";

export interface PreviewRequest { id: string; agent_key: string }

// A terminal key alone survives a new host or session. Give the mirror a
// preview-only comparison token, never a transcript path or session ID.
const salt = randomBytes(32);
export function previewStamp(snapshot: SessionSnapshot, pane: SessionSnapshot["panes"][number]) {
  return createHmac("sha256", salt).update(JSON.stringify([snapshot.herdr_lifetime, snapshot.finish_epoch,
    pane.workspace_id, pane.tab_id, pane.pane_id, pane.terminal_id, pane.agent, pane.parent_pane_id, agentSessionKey(pane.agent_session)])).digest("hex");
}

const MAX_PREVIEW_CHARS = 520;
const MAX_PROMPT_CHARS = 200;
const MAX_STEP_CHARS = 80;
const MAX_STEPS = 3;
const indentedCode = /^(?: {4}| {0,3}\t)/u;
const blockMark = /^\s*(?:#{1,6} |[-*+] |\d+[.)] |> )/u;
const inlineLink = /!?\[([^\]\n]{0,200})\]\(([^()\s]{1,2000})(?:\s+"[^"\n]{0,200}")?\)/gu;
const linkTarget = /[/.#:]/u;
const standaloneLink = /^(?:[-*] )?(?:(?:https?|file):\/\/\S+|\[[^\]]+\]\((?:(?:https?|file):\/\/|\/)[^)]*\))$/;
const secretLiteral = /-----BEGIN\b|\b(?:sk-|sk_(?:live|test)_|rk_(?:live|test)_|gh[pousr]_|github_pat_|glpat-|npm_|pypi-|AKIA|ASIA|AIza|ya29\.|SG\.|xox[baprs]-|eyJ)/;
const credentialUrl = /[a-z][a-z0-9+.-]*:\/\/[^/\s:@]+:[^/\s@]+@/i;

// Check an entire paragraph before clipping so a credential crossing the cut
// can't leave a safe prefix. Returns null when the paragraph is unsafe.
function proseParagraph(block: string): string | null {
  if (block.length > 65536 || /```|~~~/.test(block) || indentedCode.test(block)) return null;
  const lines: string[] = [];
  for (const line of block.split(/\r?\n/)) {
    if (indentedCode.test(line)) continue;
    const body = line.replace(/^(?: {0,3}> ?)+/u, "");
    const stripped = body.replace(blockMark, "");
    if (indentedCode.test(body) || indentedCode.test(stripped)) {
      if (!lines.length) return null;
      continue;
    }
    if (standaloneLink.test(body.trim())) continue;
    lines.push(stripped.replace(inlineLink, (link, label: string, target: string) => linkTarget.test(target) ? label : link));
  }
  const plain = lines.join(" ").replace(/[\p{Cc}\p{Cf}]/gu, " ");
  if (secretLiteral.test(plain) || (plain.includes("://") && credentialUrl.test(plain))) return null;
  return plain.replace(/\s+/gu, " ").trim();
}

// Skip standalone links and stop before code blocks or credential literals.
function prose(value: unknown, maxChars = MAX_PREVIEW_CHARS) {
  if (typeof value !== "string") return "";
  const body = Bun.stripANSI(value).replace(/^(?:[ \t]*\r?\n)+/, "");
  if (!body) return "";
  const paragraphs = body.split(/\r?\n[ \t]*\r?\n/);
  const parts: string[] = [];
  let length = 0;
  for (const paragraph of paragraphs) {
    const clean = proseParagraph(paragraph.trimEnd());
    if (clean === null) break;
    if (!clean) continue;
    parts.push(clean);
    length += clean.length + (parts.length > 1 ? 1 : 0);
    if (length > maxChars) break;
  }
  const cleaned = parts.join(" ");
  const short = sanitizeText(cleaned, maxChars) ?? "";
  if (!short || cleaned.length <= maxChars) return short;
  return cutText(short, maxChars - 3).trimEnd() + "…";
}

function promptProse(turn: ConversationTurn | undefined) {
  if (!turn) return "";
  const text = turn.parts.flatMap(part => part.kind === "text" && !part.failed ? [part.text] : []).join("\n\n");
  return prose(text, MAX_PROMPT_CHARS);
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

const passiveRuntimeParts = new Set(["compact", "goal_wait"]);
export const startsExchange = (turn: ConversationTurn) => turn.role === "user" && !turn.parts.some(part => passiveRuntimeParts.has(part.kind));

function needsFlush(page: ConversationResponse) {
  if (page.activity === "thinking" || page.activity === "working") return true;
  const last = page.turns.findLast(turn => turn.role !== "user" || startsExchange(turn));
  if (!last) return page.history_id === undefined || page.history_id.startsWith("unwritten:");
  if (startsExchange(last)) return true;
  if (last.role !== "assistant") return false;
  const tail = last.parts.findLast(part => part.kind !== "thinking" && part.kind !== "skill");
  return !tail || tail.kind === "tool" || (tail.kind === "text" && tail.phase === "commentary");
}

const midTurn = (agent: AgentRecord) => agent.attention === "working" || agent.attention === "blocked";

// The turn a lead is in: its request, latest note and last few different steps,
// never the exchange before it. `clock` maps the host's time to this PC's.
function currentTurn(page: ConversationResponse, agent: AgentRecord, clock: number) {
  if (!midTurn(agent)) return;
  const start = page.turns.findLastIndex(startsExchange);
  if (start < 0) return;
  const last = page.turns.slice(start + 1).findLast(turn => turn.role === "assistant");
  // A finished exchange older than "working" means the new request isn't written yet.
  // Never pass the old one off as current. A blocked lead's question is older too, but current.
  if (agent.attention === "working" && agent.changedAt && !needsFlush(page) &&
      Date.parse(last?.end_ts ?? last?.ts ?? "") < agent.changedAt) return { text: "", prompt: "", work: { steps: [] } };
  const steps: string[] = [];
  let text = "";
  for (let i = page.turns.length - 1; i > start && !(text && steps.length === MAX_STEPS); i--) {
    const turn = page.turns[i]!;
    if (turn.role !== "assistant") continue;
    for (const part of turn.parts.toReversed()) {
      if (part.kind === "text" && !text && !part.failed && (!part.phase || ["commentary", "final_answer"].includes(part.phase))) {
        text = prose(part.text);
      } else if (part.kind === "tool" && steps.length < MAX_STEPS) {
        const step = prose(describeStep(part.name, part.input), MAX_STEP_CHARS);
        if (step && step !== steps[0]) steps.unshift(step);
      }
    }
  }
  // A background result can start a turn. The request is still what the person typed.
  const typed = page.turns.findLast(turn => turn.role === "user" && turn.parts.some(part => part.kind === "text" || part.kind === "image"));
  const since = Date.parse(page.turns[start]!.ts ?? "") + clock;
  return { text, prompt: promptProse(typed), work: { ...(since > 0 && { since }), steps } };
}

function latest(page: ConversationResponse, agent: AgentRecord) {
  const turns = page.turns.slice(-65);
  const prompt = turns.findLastIndex(startsExchange);
  if (prompt < 0) return;
  // Answers can cross one prompt boundary. Actions can't. Some readers have
  // no timestamps, so use transcript order unless the clock proves a stale call.
  const previous = turns.slice(0, prompt).findLastIndex(startsExchange);
  const start = previous < 0 ? prompt : previous;
  // Bound each exchange separately so a long tool run can't bury the last reply.
  const settling = page.activity === "thinking" || page.activity === "working";
  let text = "", command = "", calls = 0, remaining = 64, final = false, blockedFinal = false, promptIndex = prompt;
  for (let i = turns.length - 1; i > start && !(text && command); i--) {
    if (i === prompt) {
      if (text) break;
      remaining = 64;
      continue;
    }
    if (!remaining) continue;
    const turn = turns[i]!;
    if (turn.role === "user" && !startsExchange(turn)) continue;
    if (turn.role !== "assistant") return;
    const at = Date.parse(turn.end_ts ?? turn.ts ?? "");
    const stale = agent.attention === "working" && agent.changedAt && at < agent.changedAt;
    for (const part of turn.parts.slice(-remaining).reverse()) {
      remaining--;
      if (!text) {
        if (part.kind === "text" && !part.failed && (!part.phase || ["commentary", "final_answer"].includes(part.phase))) {
          const candidate = prose(part.text);
          if (candidate) {
            text = candidate;
            promptIndex = i > prompt ? prompt : previous;
            // A desk may look further back. A finish must end with this exact, safe part.
            final = !settling && !blockedFinal && i > prompt && (part.phase === undefined || part.phase === "final_answer");
          } else if (i > prompt) blockedFinal = true;
        } else if (i > prompt && part.kind !== "thinking" && part.kind !== "skill") {
          blockedFinal = true;
        }
      }
      if (i > prompt && !stale && part.kind === "tool" && !part.error && part.state !== "error") {
        const label = action(part.name, part.input);
        if (label !== undefined) calls++;
        command ||= label ?? "";
      }
    }
  }
  if (!command && calls) command = `${calls} tool call${calls === 1 ? "" : "s"}`;
  return { text, command, final, prompt: promptProse(turns[promptIndex]) };
}

// The host uses the writer's transcript format, not always the pane's agent kind.
const readerAliases = new Map([["prime-agent", "pi"], ["dsh-tui", "dsh"], ["kimi-code", "kimi"]]);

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
  if (text) return { text, id: fingerprint([last.ts, text]), prompt, promptTime: user?.ts, completedFooter: false };
}

const worked = /^▸ Worked for (?:\d+h )?(?:\d+m )?\d+s(?: • .+)?$/;
// Codex's bottom status row, separate from the answer bullet and its continuations.
const footerClock = "(?:(?:1[0-2]|[1-9]):[0-5]\\d [AP]M|(?:[01]\\d|2[0-3]):[0-5]\\d)";
const turnFooter = new RegExp(`^  Worked for <?\\d+(?:ms|s|m|h)(?: \\d+(?:ms|s|m|h))*(?: • (?:[A-Z][a-z]{2} \\d{1,2}(?:, \\d{4})? at )?${footerClock})?$`);
const promptRow = /^[›»](?: |$)/;
const emptyComposer = /^[›»](?:\s+Ask Codex to do anything)?$/;
const codexInProgressTool = /^• (?:You ran|Running|Calling|Exploring|Searching|Waiting)(?:\s|$)/;
const codexWorking = /^[•◦]\s*(?:Working|Waiting for background terminals?(?:\.{3}|…)?|Reconnecting(?:\.{3}|…)?(?: waiting for network)?)\s*\([^)]*•\s*esc to interrupt\)/;
const codexProgress = /^• (?:Working|Waiting for background terminals?(?:\.{3}|…)?|Reconnecting(?:\.{3}|…)?(?: waiting for network)?) \([^)]+\)(?: |$)/;
const codexPanel = /^• (?:Updated Plan$|(?:Edited|Added|Deleted) .+ \(\+\d+ -\d+\)$|Messages to be submitted after next tool call\b|WAITING$)/;
const codexActivity = /^• (?:(?:Thinking|Reasoning|Working|Editing)(?:$|…|\.\.\.| \([^)]+\)$)|Thought for \d|(?:Error|Failed|Tool output|Tip):)/i;
const codexFolded = /^ {4,}[▸▾⌕] \S/;
const codexRecap = /^  ↳ Recap:(?: |$)/;
const codexRecapContinuation = /^ {4,}(?![▸▾⌕└│├↳•›])\S/;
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
  while (end >= 0 && seen.size < 4) {
    const trimmed = rows[end]!.line.trim();
    if (backgroundNotice.test(trimmed) && !seen.has("background")) {
      seen.add("background");
      end--;
      continue;
    }
    if (!seen.has("recap")) {
      let recapStart = end;
      while (recapStart > 0 && codexRecapContinuation.test(rows[recapStart]!.line)) recapStart--;
      if (codexRecap.test(rows[recapStart]!.line)) {
        seen.add("recap");
        end = recapStart - 1;
        continue;
      }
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

function codexScreen(value: string) {
  const parsed = codexBody(value.split(/\r?\n/).map(line => line.trimEnd()));
  if (!parsed) return;
  const { body } = parsed, end = stripCodexNotices(body);
  if (end < 1) return;
  return { ...parsed, end, footed: end >= 3 && body[end - 2] === "" && turnFooter.test(body[end - 1]!) };
}

// The last prompt above a row, with its wrapped lines.
function visiblePrompt(body: string[], before: number) {
  const at = body.findLastIndex((line, index) => index < before && promptRow.test(line));
  if (at < 0) return;
  const lines = [body[at]!.slice(2)];
  for (let i = at + 1; i < before && body[i]?.startsWith("  "); i++) lines.push(body[i]!.slice(2));
  return { at, text: lines.join("\n") };
}

// The last prompt on screen and whether its work ended, even with no answer to read.
function visibleExchange({ body, end, footed }: NonNullable<ReturnType<typeof codexScreen>>) {
  const prompt = visiblePrompt(body, end);
  return prompt && { id: fingerprint(body.slice(prompt.at, end)), prompt: prompt.text, ended: footed };
}

function visibleAnswer({ body, composer, footer, footed, end }: NonNullable<ReturnType<typeof codexScreen>>) {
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
  const prompt = visiblePrompt(body, first)?.text;
  if (text) return { text, id: fingerprint([prompt ?? "", text]), prompt, promptTime: undefined, completedFooter };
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
  const promptLines = [body[prompt]!.slice(2)];
  let i = prompt + 1;
  while (/^  \S/.test(body[i] ?? "")) promptLines.push(body[i++]!.slice(2));
  if (body[i] !== "") return;
  let text = "", command = "", progress = false, final = false;
  while (i < body.length) {
    const line = body[i++]!;
    if (!line) continue;
    if (progress) return;
    if (codexRecap.test(line)) {
      if (!text) return;
      while (i < body.length) {
        if (codexRecapContinuation.test(body[i]!)) { i++; continue; }
        let next = i;
        while (next < body.length && body[next] === "") next++;
        if (next > i && next < body.length && codexRecapContinuation.test(body[next]!)) {
          i = next + 1;
          continue;
        }
        break;
      }
      continue;
    }
    final = false;
    // Trailing status segments after the parenthesis are never read.
    if (codexProgress.test(line)) {
      progress = true;
      while (body[i]?.startsWith("  └ ")) i++;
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
      if (codexRecap.test(body[i]!)) break;
      if (/^  [└│├↳▸•›]/.test(body[i]!)) return;
      message.push(body[i++]!.slice(2));
    }
    const opening = message.join("\n");
    while (body[i] === "" || /^  \S/.test(body[i] ?? "")) {
      if (codexRecap.test(body[i]!)) break;
      if (/^  [└│├↳▸•›]/.test(body[i]!)) return;
      i++;
    }
    const answer = prose(opening);
    final = !!answer;
    text = answer || text;
  }
  if (working !== progress) return;
  const step = /^\d/.test(command) ? command : command && describeCommand(command);
  return { text, command, final, prompt: prose(promptLines.join("\n"), MAX_PROMPT_CHARS),
    ...(working && { work: { steps: step ? [step] : [] } }) };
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

const MAX_PREVIEW_CONCURRENCY = 4;
const MAX_URGENT_CONCURRENCY = 6;
const MAX_PREVIEW_QUEUE = 12;
const BURST_WINDOW_MS = 500;
const PREVIEW_TIMEOUT_MS = 5000;
const FINISH_RETRY_DELAYS = [120, 280, 500] as const;
const FINISH_SETTLE_BUDGET_MS = 3200;
const ETAG_CACHE_MAX = 128;

type PassiveSnapshot = {
  sessions: Awaited<ReturnType<ReturnType<typeof createNativeClient>["sessions"]["list"]>>;
  snapshot: SessionSnapshot;
};
type PassiveLoader = (machineId: string, signal: AbortSignal, freshAfter?: number) => Promise<PassiveSnapshot | undefined>;

export interface CachedConversation {
  stamp: string;
  etag: string;
  page: ConversationResponse;
  serverTime?: string;
  clock: number;
}

export interface PreviewShared {
  cache: Map<string, CachedConversation>;
  remember: (key: string, entry: CachedConversation) => void;
  loadPassive: PassiveLoader;
  nextSnapshotSeq: () => number;
}

export interface DeskPreviewHandle {
  (request: PreviewRequest): Promise<void>;
  notify(agentKey: string): void;
  shared: PreviewShared;
}

function samePreviewAgent(current: AgentRecord | undefined, agent: AgentRecord) {
  return !!current && current.freshness === "live" && !current.refusal && !current.helper && !current.parentKey &&
    current.previewStamp === agent.previewStamp && current.machineId === agent.machineId &&
    current.workspaceId === agent.workspaceId && current.paneId === agent.paneId &&
    current.terminalId === agent.terminalId && current.agentKind === agent.agentKind &&
    current.target?.binding === agent.target?.binding && current.attention === agent.attention &&
    current.changedAt === agent.changedAt && current.finish?.epoch === agent.finish?.epoch &&
    current.finish?.id === agent.finish?.id && current.finishSeen === agent.finishSeen;
}

export function deskPreviews(config: HttpTransportOptions, send: Send, owner: AbortSignal, world: () => WorldModel): DeskPreviewHandle {
  const client = createOvisClient(config);
  interface QueuedSlot {
    agentKey: string;
    urgent: boolean;
    controller: AbortController;
    resolve: (granted: boolean) => void;
  }
  interface InflightSnapshot {
    seq: number;
    controller: AbortController;
    waiters: number;
    promise: Promise<PassiveSnapshot | undefined>;
  }
  const pending = new Map<string, AbortController>();
  const queued = new Map<string, QueuedSlot>();
  const waitQueue: QueuedSlot[] = [];
  const starts: number[] = [];
  const cache = new Map<string, CachedConversation>();
  const waiters = new Map<string, () => void>();
  const inflightSnapshots = new Map<string, InflightSnapshot>();
  let snapshotSeq = 0;

  const loadPassive: PassiveLoader = (machineId, signal, freshAfter = 0) => {
    if (owner.aborted || signal.aborted) return Promise.resolve(undefined);
    let entry = inflightSnapshots.get(machineId);
    if (!entry || entry.seq < freshAfter || entry.controller.signal.aborted) {
      const controller = new AbortController();
      const fetchSignal = AbortSignal.any([owner, controller.signal]);
      const seq = ++snapshotSeq;
      const created: InflightSnapshot = {
        seq,
        controller,
        waiters: 0,
        promise: fetchPassiveSnapshot(client.transport, machineId, fetchSignal).finally(() => {
          if (inflightSnapshots.get(machineId) === created) inflightSnapshots.delete(machineId);
        }),
      };
      inflightSnapshots.set(machineId, created);
      entry = created;
    }
    entry.waiters++;
    const active = entry;
    return new Promise<PassiveSnapshot | undefined>(resolve => {
      let settled = false;
      const finish = (value: PassiveSnapshot | undefined) => {
        if (settled) return;
        settled = true;
        signal.removeEventListener("abort", onAbort);
        active.waiters--;
        if (active.waiters <= 0 && !active.controller.signal.aborted) {
          if (inflightSnapshots.get(machineId) === active) inflightSnapshots.delete(machineId);
          active.controller.abort();
        }
        resolve(value);
      };
      const onAbort = () => finish(undefined);
      signal.addEventListener("abort", onAbort, { once: true });
      active.promise.then(finish, () => finish(undefined));
    });
  };
  const nextSnapshotSeq = () => ++snapshotSeq;

  function releaseQueue(slot: QueuedSlot, granted: boolean) {
    const idx = waitQueue.indexOf(slot);
    if (idx >= 0) waitQueue.splice(idx, 1);
    if (queued.get(slot.agentKey) === slot) queued.delete(slot.agentKey);
    slot.resolve(granted);
  }

  function pump() {
    while (waitQueue.length) {
      const next = waitQueue[0]!;
      const limit = next.urgent ? MAX_URGENT_CONCURRENCY : MAX_PREVIEW_CONCURRENCY;
      if (pending.size >= limit) break;
      waitQueue.shift();
      if (queued.get(next.agentKey) === next) queued.delete(next.agentKey);
      if (owner.aborted || next.controller.signal.aborted) {
        next.resolve(false);
        continue;
      }
      pending.set(next.agentKey, next.controller);
      next.resolve(true);
    }
  }

  owner.addEventListener("abort", () => {
    cache.clear();
    waiters.clear();
    for (const entry of inflightSnapshots.values()) entry.controller.abort();
    inflightSnapshots.clear();
    while (waitQueue.length) {
      const slot = waitQueue.shift()!;
      slot.controller.abort();
      slot.resolve(false);
    }
    queued.clear();
    void client.close();
  }, { once: true });

  function remember(key: string, entry: CachedConversation) {
    cache.delete(key);
    cache.set(key, entry);
    if (cache.size > ETAG_CACHE_MAX) cache.delete(cache.keys().next().value!);
  }

  function waitForActivity(key: string, ms: number, signal: AbortSignal) {
    return new Promise<void>(resolve => {
      const done = () => {
        if (waiters.get(key) === wake) waiters.delete(key);
        signal.removeEventListener("abort", wake);
        resolve();
      };
      const wake = () => { clearTimeout(timer); done(); };
      const timer = setTimeout(done, ms);
      waiters.set(key, wake);
      signal.addEventListener("abort", wake, { once: true });
    });
  }

  const request = async ({ id, agent_key }: PreviewRequest) => {
    if (owner.aborted || typeof id !== "string" || !/^[A-Za-z0-9_.:-]{1,128}$/.test(id) || typeof agent_key !== "string") return;
    const agent = world().agents[agent_key];
    if (world().needsSnapshot || !agent?.previewStamp || agent.refusal || agent.freshness !== "live" || agent.helper || agent.parentKey ||
        !agent.capabilities.reply_final) return;
    const urgent = agent.attention === "done" && !agent.finishSeen;
    const existing = pending.get(agent_key);
    const waiting = queued.get(agent_key);
    if (existing) {
      if (!urgent) return;
      existing.abort();
    }
    if (waiting) {
      if (!urgent) return;
      waiting.controller.abort();
      releaseQueue(waiting, false);
    }
    if (!urgent) {
      const now = performance.now();
      while (starts.length && starts[0]! <= now - BURST_WINDOW_MS) starts.shift();
      if (starts.length >= MAX_PREVIEW_CONCURRENCY) return;
      if (pending.size >= MAX_PREVIEW_CONCURRENCY && waitQueue.length >= MAX_PREVIEW_QUEUE) return;
      starts.push(now);
    }
    const controller = new AbortController();
    const limit = urgent ? MAX_URGENT_CONCURRENCY : MAX_PREVIEW_CONCURRENCY;
    if (!existing && pending.size >= limit) {
      const granted = await new Promise<boolean>(resolve => {
        const slot: QueuedSlot = { agentKey: agent_key, urgent, controller, resolve };
        queued.set(agent_key, slot);
        if (urgent) waitQueue.unshift(slot);
        else waitQueue.push(slot);
      });
      if (!granted) return;
    } else {
      pending.set(agent_key, controller);
    }
    const startedAt = performance.now();
    const signal = AbortSignal.any([owner, controller.signal, AbortSignal.timeout(PREVIEW_TIMEOUT_MS)]);
    try {
      if (owner.aborted || controller.signal.aborted || !samePreviewAgent(world().agents[agent_key], agent)) return;
      let result = await verifiedPreview(client, world, agent, signal, "desk", false, cache, remember, loadPassive, nextSnapshotSeq);
      if (result && urgent && !result.preview?.final && result.flushing) {
        const settleDeadline = startedAt + FINISH_SETTLE_BUDGET_MS;
        for (const delayMs of FINISH_RETRY_DELAYS) {
          const left = settleDeadline - performance.now();
          if (left <= 0 || signal.aborted || !samePreviewAgent(world().agents[agent_key], agent)) break;
          await waitForActivity(agent_key, Math.min(delayMs, left), signal);
          if (signal.aborted || !samePreviewAgent(world().agents[agent_key], agent)) return;
          const next = await verifiedPreview(client, world, agent, signal, "desk", false, cache, remember, loadPassive, nextSnapshotSeq);
          if (!next) {
            if (owner.aborted || controller.signal.aborted || !samePreviewAgent(world().agents[agent_key], agent)) return;
            break;
          }
          if (!next.unverified) result = next;
          if (!next.unverified && (next.preview?.final || !next.flushing)) break;
        }
      }
      if (!result || result.unverified || owner.aborted || controller.signal.aborted || !samePreviewAgent(world().agents[agent_key], agent)) return;
      const { conversation, preview } = result;
      send({ type: "desk.preview", id, agent_key, ...(conversation && { conversation }),
        ...(agent.attention === "done" && preview?.final && { final: true }),
        ...(preview?.prompt && { prompt: preview.prompt }),
        text: preview?.text ?? "", command: preview?.command ?? "", ...(preview?.work && { work: preview.work }) });
    } finally {
      if (pending.get(agent_key) === controller) {
        pending.delete(agent_key);
        waiters.delete(agent_key);
      }
      pump();
    }
  };
  return Object.assign(request, {
    notify(agentKey: string) { waiters.get(agentKey)?.(); },
    shared: { cache, remember, loadPassive, nextSnapshotSeq },
  });
}

async function fetchPassiveSnapshot(transport: OvisTransport, machineId: string, signal: AbortSignal): Promise<PassiveSnapshot | undefined> {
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
  try {
    const sessions = await pc.sessions.list({ signal });
    if (!passive) return;
    const { snapshot } = await passive.json() as { snapshot: SessionSnapshot };
    return { sessions, snapshot };
  } catch {
    return;
  }
}

export type VerifiedPane = SessionSnapshot["panes"][number];

/** Coalesces concurrent passive snapshot reads per machine under one shared signal. */
export function cachedPassiveLoader(transport: OvisTransport, sharedSignal: AbortSignal): PassiveLoader {
  const inflight = new Map<string, Promise<PassiveSnapshot | undefined>>();
  return (machineId, signal) => {
    if (sharedSignal.aborted || signal.aborted) return Promise.resolve(undefined);
    let pending = inflight.get(machineId);
    if (!pending) {
      pending = fetchPassiveSnapshot(transport, machineId, sharedSignal);
      inflight.set(machineId, pending);
    }
    return pending;
  };
}

export interface SpeechCandidate {
  conversation?: string;
  transcript?: string;
  answer?: { text: string; id: string; prompt?: string; promptTime?: string | null; completedFooter: boolean };
  exchange?: { id: string; prompt: string; ended: boolean };
  visible: boolean;
  awaitingHistory: boolean;
  receivedAt: number;
  serverTime?: string;
  etag?: string;
  notModified: boolean;
  page?: ConversationResponse;
}

export interface TalkVerify {
  before?: VerifiedPane;
  after?: (pane: Promise<VerifiedPane | undefined>, readSignal: AbortSignal) => void;
  onCandidate?: (candidate: SpeechCandidate) => void;
}

export function freshRevisionMatch(agent: AgentRecord, pane: VerifiedPane): boolean {
  return (pane.agent_status === agent.attention || (agent.finishSeen === true && pane.agent_status === "done")) &&
    statusTime(pane.agent_status, pane) === agent.changedAt && (!agent.finish || agent.finish.id === pane.finish_id);
}

// The roster verifies bindings/refusals; only the passive snapshot also
// names the foreground process, host lifetime and terminal turn.
export async function verifiedOccupant(transport: OvisTransport, agent: AgentRecord, signal: AbortSignal,
  check: "mirror" | "fresh-revision" | "submit" = "mirror", loadPassive?: PassiveLoader, freshAfter = 0) {
  const { machineId, paneId, terminalId, workspaceId, agentKind, target } = agent;
  const loaded = loadPassive
    ? await loadPassive(machineId, signal, freshAfter)
    : await fetchPassiveSnapshot(transport, machineId, signal);
  if (!loaded) return;
  const { sessions, snapshot } = loaded;
  const rows = sessions.filter(r => r.paneId === paneId);
  const panes = snapshot.panes.filter(p => p.pane_id === paneId);
  const row = rows[0], pane = panes[0];
  if (rows.length !== 1 || panes.length !== 1 || !row || !pane || deskRefusal(row) || !!pane.parent_pane_id !== !!agent.helper ||
      pane.turn_failed || pane.restore_error || (pane.agent_session && pane.agent_session.agent !== agentKind) ||
      !terminalId?.trim() || !workspaceId?.trim() || !row.tabId?.trim() || row.tabId !== pane.tab_id ||
      row.terminalId !== terminalId || pane.terminal_id !== terminalId || row.workspaceId !== workspaceId || pane.workspace_id !== workspaceId ||
      row.agent !== agentKind || pane.agent !== agentKind || row.target?.binding !== target?.binding ||
      !sameAgentSession(row.session, pane.agent_session) || previewStamp(snapshot, pane) !== agent.previewStamp ||
      row.status !== pane.agent_status) return;
  if (check === "submit") return pane;
  if (!freshRevisionMatch(agent, pane) ||
      (check === "mirror" && agent.previewRevision !== undefined && pane.revision < agent.previewRevision)) return;
  return pane;
}

async function readConversationCached(
  transport: OvisTransport,
  machineId: string,
  paneId: string,
  prompts: number,
  signal: AbortSignal,
  cached?: CachedConversation,
): Promise<{ page?: ConversationResponse; etag?: string; notModified: boolean; pendingRead: boolean }> {
  const url = conversationUrl(paneId, machineId, { prompts });
  let etag: string | undefined;
  let notModified = false;
  let pendingRead = false;
  const page = await readConversation<ConversationResponse | undefined>(async (path, init) => {
    const response = await transport.fetch(path, init);
    etag = response.headers.get("etag") ?? undefined;
    if (response.status === 304 && cached) {
      notModified = true;
      return cached.page;
    }
    if (response.status === 503) {
      const body = await response.json().catch(() => undefined) as { code?: unknown; error?: { code?: unknown } } | undefined;
      if ((body?.error?.code ?? body?.code) === "conversation_read_pending") {
        pendingRead = true;
        return undefined;
      }
    }
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    return await response.json() as ConversationResponse;
  }, url, { signal, etag: cached?.etag });
  return { page, etag: etag ?? cached?.etag, notModified, pendingRead };
}

export async function verifiedPreview(client: ReturnType<typeof createOvisClient>, world: () => WorldModel,
  agent: AgentRecord, signal: AbortSignal, purpose: "desk" | "talk" = "desk", confirmingVisible = false,
  etagCache?: Map<string, CachedConversation>, remember?: (key: string, entry: CachedConversation) => void,
  loadPassive?: PassiveLoader, nextSnapshotSeq?: () => number, talkVerify?: TalkVerify) {
    const { key: agent_key, machineId, paneId, workspaceId, agentKind, target } = agent;
    const pc = client.machine(machineId);
    // A repaint need not reach the mirror before a speech read ends. Match
    // visible reads to the fresh revision and check again after reading.
    const speech = purpose !== "desk";
    const occupant = (freshAfter = 0) => verifiedOccupant(client.transport, agent, signal, speech ? "fresh-revision" : "mirror", loadPassive, freshAfter);
    const sameOccupant = (live?: AgentRecord) => !!live && live.freshness === "live" && !live.refusal &&
      live.machineId === machineId && live.workspaceId === workspaceId && live.paneId === paneId &&
      live.terminalId === agent.terminalId && live.agentKind === agentKind &&
      live.target?.binding === target?.binding && live.previewStamp === agent.previewStamp;
    const current = () => !signal.aborted && !world().needsSnapshot && (speech
      ? sameOccupant(world().agents[agent_key]) && world().agents[agent_key]!.capabilities.speak
      : samePreviewAgent(world().agents[agent_key], agent));
    const visibleEligible = (pane: VerifiedPane) => agentKind === "codex" && ["working", "idle", "done"].includes(agent.attention) &&
      Number.isSafeInteger(pane.revision) && pane.revision >= 0 && !pane.scroll?.offset_from_bottom &&
      pane.state_labels?.["ovis.view"] !== "work" && (target || !pane.agent_session) &&
      (speech || agent.previewRevision !== undefined || agent.changedAt || agent.finish);
    try {
      if (!current()) return;
      const session = pc.sessions.get(paneId);
      const reader = agentKind ? readerAliases.get(agentKind) ?? agentKind : agentKind;
      const readVisible = () => session.terminal.read({ source: "visible", format: "text", lines: speech ? undefined : 120, signal });
      const cached = agent.previewStamp ? etagCache?.get(agent_key) : undefined;
      const validCache = cached && cached.stamp === agent.previewStamp ? cached : undefined;
      const reusedBefore = Boolean(speech && !confirmingVisible && talkVerify?.before && freshRevisionMatch(agent, talkVerify.before));
      let freshBefore = !reusedBefore;
      const prompts = speech && !etagCache ? 1 : 2;
      const readScope = new AbortController();
      const readSignal = AbortSignal.any([signal, readScope.signal]);
      const fetchHistory = () => {
        const req = speech && !etagCache
          ? session.read({ prompts, signal: readSignal }).then(page => ({
            page: page as ConversationResponse | undefined, etag: undefined, notModified: false, pendingRead: false,
          }))
          : readConversationCached(client.transport, machineId, paneId, prompts, readSignal, validCache);
        return req.then(res => ({ ...res, receivedAt: performance.now(), receivedWall: Date.now() }), () => undefined);
      };
      let before: VerifiedPane | undefined;
      let historyPromise: ReturnType<typeof fetchHistory>;
      if (speech) {
        // Overlap the pre-read occupant check with history fetch for explicit speech reads;
        // abort and discard history immediately if occupant verification fails.
        const beforePromise = reusedBefore ? Promise.resolve(talkVerify!.before!) : occupant();
        historyPromise = fetchHistory();
        before = await beforePromise;
        if (!before || !current()) {
          readScope.abort();
          return;
        }
      } else {
        before = await occupant();
        if (!before || !current()) return;
        historyPromise = fetchHistory();
      }
      const canReadVisible = visibleEligible(before);
      // Only overlap a repeat of an unbound speech fallback. The current
      // history response still decides whether we can use the screen at all.
      const pending = speech && confirmingVisible && !target && canReadVisible ? readVisible().catch(() => undefined) : undefined;
      const historyResult = await historyPromise;
      if (!historyResult) return;
      const { page, etag, notModified, pendingRead, receivedAt, receivedWall } = historyResult;
      const clock = notModified ? validCache?.clock ?? 0 : receivedWall - Date.parse(page?.server_time ?? "") || 0;
      const serverTime = notModified
        ? (validCache?.serverTime ? new Date(receivedWall - clock).toISOString() : undefined)
        : page?.server_time;
      if (pendingRead) {
        if (speech || agent.attention !== "done") return;
        const after = await occupant(nextSnapshotSeq?.() ?? 0);
        if (!current() || !after || after.agent_status !== before.agent_status ||
            after.finish_id !== before.finish_id || after.turn_failed !== before.turn_failed) return;
        return { conversation: undefined, transcript: undefined, preview: undefined, answer: undefined, exchange: undefined,
          visible: false, awaitingHistory: false, flushing: true, unverified: true, receivedAt, serverTime: undefined,
          etag: undefined, notModified: false, verifiedPane: after };
      }
      // Older Ovis hosts still send a legacy `recovery` flag on conversation reads.
      if (!page || (page as ConversationResponse & { recovery?: unknown }).recovery || !Array.isArray(page.turns)) return;
      const notFound = page.source === "scrollback" && page.unavailable === "not_found" &&
        page.history_id === undefined && !page.turns.length;
      const canRetryNotFound = !speech && notFound && agent.attention === "done";
      let preview, conversation, transcript, answer, exchange, awaitingHistory = false, visible = false, flushing = false, unverified = false;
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
        } else {
          const rest = latest(page, agent), turn = currentTurn(page, agent, clock);
          preview = turn ? { command: rest?.command ?? "", final: false, ...turn } : rest && { ...rest, work: undefined };
          flushing = !preview?.final && needsFlush(page);
        }
      } else if (agentKind === "codex" && page.source === "scrollback" && page.history_id === undefined && !page.turns.length &&
          (page.unavailable === "not_found" || page.unavailable === "no_reader")) {
        if (!current()) return;
        if (reusedBefore) {
          const fresh = await occupant();
          if (!fresh || !current()) return;
          before = fresh;
          freshBefore = true;
        }
        if (!visibleEligible(before)) {
          if (!canRetryNotFound) return;
          flushing = true;
          unverified = true;
        } else {
          const read = await (pending ?? readVisible().catch(() => undefined));
          if (!read || read.pane_id !== paneId || read.workspace_id !== workspaceId || read.tab_id !== before.tab_id || read.revision !== before.revision ||
              read.source !== "visible" || read.format !== "text" || read.truncated !== false) {
            if (!canRetryNotFound) return;
            flushing = true;
            unverified = true;
          } else {
            visible = true;
            if (speech) {
              const screen = codexScreen(read.text);
              answer = screen && visibleAnswer(screen);
              exchange = screen && visibleExchange(screen);
            } else {
              preview = visibleCodex(read.text, agent.attention === "working");
              flushing = canRetryNotFound && !preview?.final;
            }
          }
        }
      } else if (speech && notFound) awaitingHistory = true;
      else if (canRetryNotFound) {
        flushing = true;
        unverified = true;
      } else return;
      let verifiedPane: VerifiedPane = before;
      if (!notModified || (speech && talkVerify?.after)) {
        if (!current()) return;
        let after: VerifiedPane | undefined;
        if (speech && talkVerify?.after) {
          const submitAfter = verifiedOccupant(client.transport, agent, signal, "submit", loadPassive, nextSnapshotSeq?.() ?? 0);
          talkVerify.after(submitAfter, signal);
          const checked = await submitAfter;
          after = checked && freshRevisionMatch(agent, checked) ? checked : undefined;
        } else {
          const afterPromise = occupant(nextSnapshotSeq?.() ?? 0);
          if (speech && !notModified && freshBefore) {
            talkVerify?.onCandidate?.({ conversation, transcript, answer, exchange, visible, awaitingHistory,
              receivedAt, serverTime, etag, notModified, ...(!visible && { page }) });
          }
          after = await afterPromise;
        }
        if (!current() || !after || after.agent_status !== before.agent_status ||
            after.finish_id !== before.finish_id || after.turn_failed !== before.turn_failed) return;
        if (visible && (after.revision !== before.revision || !Bun.deepEquals(after.core_status_time, before.core_status_time) ||
            !Bun.deepEquals(after.scroll?.offset_from_bottom, before.scroll?.offset_from_bottom))) {
          if (!canRetryNotFound) return;
          visible = false;
          preview = undefined;
          flushing = true;
          unverified = true;
        }
        verifiedPane = after;
      } else if (!current()) return;
      if (!notModified && etag && agent.previewStamp && !visible && page.source !== "scrollback" && !page.unavailable) {
        remember?.(agent_key, { stamp: agent.previewStamp, etag, page, serverTime: page.server_time, clock });
      }
      return { conversation, transcript, preview, answer, exchange, visible, awaitingHistory, flushing, unverified,
        receivedAt, serverTime, etag, notModified, verifiedPane, ...(speech && !visible && { page }) };
    } catch { /* Never refresh the desk on a failed read. */ }
}
