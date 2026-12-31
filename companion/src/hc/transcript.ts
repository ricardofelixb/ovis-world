import { exec, type ExecClient } from "./exec";
import { prose } from "./prose";
import type { Terminal } from "./roster";
import { describeStep } from "./steps";

export type TranscriptPreview = {
  prompt: string; text: string; command: string; work?: { since?: number; steps: string[] };
};

type Fields = Record<string, unknown>;
const obj = (value: unknown): Fields => value && typeof value === "object" ? value as Fields : {};
const str = (value: unknown) => typeof value === "string" ? value : "";
const list = (value: unknown) => Array.isArray(value) ? value.map(obj) : [];
const date = (value: unknown) => Date.parse(str(value)) || undefined;
const messageText = (value: unknown) => typeof value === "string" ? value : list(value)
  .filter(part => ["text", "input_text", "output_text"].includes(str(part.type))).map(part => str(part.text)).join("\n\n");

export function parseTranscript(kind: string, tail: string, working: boolean): TranscriptPreview | undefined {
  let prompt = "", note = "", final = "", command = "", since: number | undefined;
  let hasUser = false;
  const steps = new Set<string>();
  function begin(at?: number) {
    prompt = note = final = command = "";
    hasUser = false;
    since = at;
    steps.clear();
  }
  function user(raw: string, at?: number) {
    if (!raw.trim()) return;
    begin(since && !hasUser && kind === "codex" ? since : at);
    hasUser = true;
    prompt = prose(raw, 200);
  }
  function assistant(raw: string, answer: boolean) {
    if (!raw.trim()) return;
    if (answer) final = prose(raw);
    else note = prose(raw);
  }
  function tool(name: unknown, input: unknown) {
    const step = describeStep(str(name), input);
    if (!step) return;
    command = step[0];
    steps.delete(step[1]);
    steps.add(step[1]);
    if (steps.size > 3) steps.delete(steps.values().next().value!);
  }
  for (const line of tail.split("\n")) {
    let row: Fields;
    try { row = obj(JSON.parse(line)); } catch { continue; } // The bounded tail may begin or end mid-record.
    const at = date(row.timestamp ?? row.created_at);
    switch (kind) {
      case "codex": {
        const p = obj(row.payload);
        if (row.type === "event_msg" && p.type === "task_started") {
          begin(typeof p.started_at === "number" ? p.started_at * 1000 : at);
        } else if (row.type === "response_item") {
          if (p.type === "message") {
            const raw = messageText(p.content);
            if (p.role === "user" && !/^\s*<(?:environment_context|user_instructions|permissions instructions|collaboration_mode|turn_aborted)\b|^\s*# AGENTS\.md instructions/u.test(raw)) user(raw, at);
            if (p.role === "assistant" && (p.phase == null || p.phase === "commentary" || p.phase === "final_answer")) {
              assistant(raw, p.phase !== "commentary");
            }
          }
          if (p.type === "function_call" || p.type === "custom_tool_call") tool(p.name, p.arguments ?? p.input);
        }
        break;
      }
      case "claude": case "pi": {
        if (kind === "pi" ? row.type !== "message" : row.isSidechain || !["user", "assistant"].includes(str(row.type))) break;
        const m = obj(row.message);
        const raw = messageText(m.content);
        if (m.role === "user" && !row.toolUseResult && !row.isMeta && !/^\s*<(?:local-command|command-|system-reminder)/.test(raw)) user(raw, at);
        if (m.role !== "assistant") break;
        const calls = list(m.content).filter(part => part.type === "tool_use" || part.type === "toolCall");
        const stop = m.stopReason ?? m.stop_reason;
        if (stop === "error" || stop === "aborted") break;
        assistant(raw, !calls.length && stop !== "tool_use" && stop !== "toolUse");
        for (const call of calls) tool(call.name, call.input ?? call.arguments);
        break;
      }
      case "agy": {
        if (row.type === "USER_INPUT") user(str(row.content), at);
        if (row.type !== "PLANNER_RESPONSE") break;
        const calls = list(row.tool_calls);
        // Planner output can precede a separate tool-call row; it's still a live note.
        const raw = str(row.content);
        assistant(raw, false);
        if (calls.length) final = "";
        else assistant(raw, true);
        for (const call of calls) tool(call.name, call.args);
        break;
      }
    }
  }
  if (!hasUser && !note && !final && !command && !steps.size) return;
  return { prompt, text: working ? note : final, command, ...(working && { work: { since, steps: [...steps] } }) };
}

// Resolve only a process-owned descriptor or an exact per-terminal session ID.
// Keep this POSIX for hc machines that don't have Bun (or Python) installed.
const probe = String.raw`
kind=$1 pid=$2 id=$3 pi_dir=$4 pi_override=$5
unique() { awk 'NF && !seen[$0]++ { path=$0; n++ } END { if (n==1) print path; else if (n>1) exit 1 }'; }
descriptors() {
  [ -n "$pid" ] || return 0
  if [ -d /proc ]; then
    for fd in /proc/"$pid"/fd/*; do readlink "$fd"; done
  elif command -v lsof >/dev/null 2>&1; then
    lsof -Fn -p "$pid" | sed -n 's/^n\//\//p'
  fi
}
from_fds() {
  descriptors | while IFS= read -r path; do
    case "$kind:$path" in
      codex:"$HOME"/.codex/sessions/*/rollout-*.jsonl|pi:"$HOME"/.pi/agent/sessions/*/*_*.jsonl|agy:"$HOME"/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl)
        ;;
      claude:/tmp/claude-*/*/*/tasks|claude:/private/tmp/claude-*/*/*/tasks)
        path=$(dirname "$path"); session="$(basename "$path")"
        project=$(basename "$(dirname "$path")")
        [ "$project" != .. ] && [ "$session" != .. ] || continue
        path="$HOME/.claude/projects/$project/$session.jsonl";;
      *) continue;;
    esac
    [ ! -L "$path" ] && [ -f "$path" ] && printf '%s\n' "$path"
  done
}
from_id() {
  [ -n "$id" ] || return 0
  case "$kind" in
    codex) find "$HOME/.codex/sessions" -type f -name "rollout-????-??-??T??-??-??-$id.jsonl" ;;
    claude) for p in "$HOME"/.claude/projects/*/"$id.jsonl"; do [ ! -L "$p" ] && [ -f "$p" ] && printf '%s\n' "$p"; done ;;
    pi) for dir in "$pi_override" "$HOME/.pi/agent/sessions/$pi_dir"; do
      [ -n "$dir" ] || continue
      for p in "$dir/"*_"$id.jsonl"; do [ ! -L "$p" ] && [ -f "$p" ] && printf '%s\n' "$p"; done
    done ;;
    agy) p="$HOME/.gemini/antigravity-cli/brain/$id/.system_generated/logs/transcript.jsonl"
      [ ! -L "$p" ] && [ -f "$p" ] && printf '%s\n' "$p" ;;
  esac
}
path=$(from_id 2>/dev/null | unique) || exit 1
[ -n "$path" ] || path=$(from_fds 2>/dev/null | unique) || exit 1
[ -n "$path" ] || exit 1
exec tail -c 262144 "$path"
`;

const safeId = (value?: string) => value && /^[a-zA-Z0-9][a-zA-Z0-9_-]{0,127}$/.test(value) ? value : "";
const codexValueOption = /^(?:-[acCimps]|--(?:add-dir|ask-for-approval|cd|config|disable|enable|env|image|local-provider|model|profile|remote|remote-auth-token-env|sandbox))$/;

function sessionArg(argv: string[], kind: string) {
  const flags = kind === "pi" ? ["--session", "--session-id"] : ["--resume"];
  for (let i = 1; i < argv.length && argv[i] !== "--"; i++) {
    const arg = argv[i]!;
    const flag = flags.find(option => arg === option || arg.startsWith(`${option}=`));
    if (flag) return arg === flag ? argv[i + 1] : arg.slice(flag.length + 1);
  }
  if (kind !== "codex") return;
  // Only the first positional token can be the resume subcommand, not an option value or a prompt.
  for (let i = 1; i < argv.length && argv[i] !== "--"; i++) {
    const arg = argv[i]!;
    if (codexValueOption.test(arg)) i++;
    else if (!arg.startsWith("-")) return arg === "resume" ? argv[i + 1] : undefined;
  }
}

function piSessionDir(argv: string[]) {
  const prefix = "PI_CODING_AGENT_SESSION_DIR=";
  for (const arg of argv) {
    if (arg === "--") break;
    if (!arg.startsWith(prefix)) continue;
    const path = arg.slice(prefix.length);
    if (path.startsWith("/") && !/[\x00-\x1f\x7f]/.test(path)) return path.replace(/\/+$/, "") || "/";
  }
}

export async function readTranscript(client: ExecClient, on: string | undefined, terminal: Terminal, kind: string,
  working: boolean, signal: AbortSignal): Promise<TranscriptPreview | undefined> {
  if (!["codex", "claude", "pi", "agy"].includes(kind) || signal.aborted) return;
  const foreground = terminal.foreground?.argv ?? [];
  const label = terminal.labels?.["alma.session"];
  const prefix = `${kind}:id:`;
  const id = safeId(sessionArg(foreground, kind)) || safeId(sessionArg(terminal.argv, kind))
    || safeId(label?.startsWith(prefix) ? label.slice(prefix.length) : undefined);
  const pid = terminal.foreground?.pid;
  const process = Number.isSafeInteger(pid) && pid! > 0 ? String(pid) : "";
  if (!process && !id) return;
  const cwd = terminal.foreground?.cwd || terminal.cwd;
  const piDir = `--${cwd.replace(/^[/\\]/, "").replace(/[/\\:]/g, "-")}--`;
  const piOverride = kind === "pi" ? piSessionDir(foreground) ?? piSessionDir(terminal.argv) ?? "" : "";
  try {
    const result = await exec(client, { on }, ["sh", "-c", probe, "sh", kind, process, id, piDir, piOverride],
      AbortSignal.any([signal, AbortSignal.timeout(900)]), undefined, 0.75);
    if (result.code === 0) return parseTranscript(kind, result.stdout.toString("utf8"), working);
  } catch { /* Unavailable or unsupported: use the visible screen. */ }
}
