import { patchFiles, patchText } from "./protocol";

const PATHS = ["file_path", "notebook_path", "path", "AbsolutePath", "TargetFile", "Path"];

function shortPath(path: string) {
  return path.split(/[\\/]/).filter(Boolean).slice(-2).join("/");
}

function onFile(verb: string, args: Record<string, unknown>) {
  const path = PATHS.map(key => args[key]).find(value => typeof value === "string");
  return `${verb} ${typeof path === "string" && shortPath(path) || "a file"}`;
}

function onPatch(patch: string) {
  const [first, ...rest] = patchFiles(patch);
  return `Editing ${first ? shortPath(first) : "files"}${rest.length ? ` and ${rest.length} more` : ""}`;
}

function parse(input: string): Record<string, unknown> {
  try {
    const args: unknown = JSON.parse(input);
    if (args && typeof args === "object") return args as Record<string, unknown>;
  } catch { /* A raw command or script. */ }
  return {};
}

// Most telling first: a command that searches and then tests is running tests.
const COMMANDS: [RegExp, string][] = [
  [/^(?:(?:bun|npm|pnpm|yarn|cargo|go|make|deno|swift) (?:run )?test|(?:(?:npx|bunx|uvx|uv run|poetry run|python3? -m) )?(?:pytest|vitest|jest|playwright)|\S*\btest[\w-]*\.sh)\b/, "Running tests"],
  [/^(?:(?:bun|npm|pnpm|yarn|cargo|go|docker|swift) (?:run )?build|make|cmake|xcodebuild|\S*gradlew?)\b/, "Building"],
  [/^(?:bun|npm|pnpm|yarn|pip3?|brew|cargo|uv) (?:install|add|sync|ci)\b/, "Installing dependencies"],
  [/^(?:(?:(?:npx|bunx) )?(?:tsc|eslint|oxlint|biome|ruff|mypy|shellcheck)|(?:bun|npm|pnpm|yarn) (?:run )?(?:lint|typecheck|check|format)|cargo (?:check|clippy|fmt))\b/, "Checking the code"],
  [/^git push\b/, "Pushing changes"],
  [/^git (?:add|commit)\b/, "Committing changes"],
  [/^git (?:merge|rebase|cherry-pick)\b/, "Merging branches"],
  [/^gh (?:pr checks|run)\b/, "Checking CI"],
  [/^gh pr\b/, "Working on a pull request"],
  [/^gh\b/, "Checking GitHub"],
  [/^ssh\b/, "Working on another PC"],
  [/^(?:curl|wget)\b/, "Making a web request"],
  [/^(?:python3?|node|bun|deno|ruby)\b/, "Running a script"],
  [/^git (?:diff|show|status|log|blame)\b/, "Reviewing changes"],
  [/^git\b/, "Working in git"],
  [/^(?:rg|grep|find|fd|ls|tree)\b/, "Searching the code"],
];

// Shell and script words that never name the program being run.
const PLUMBING = /^(?:_|async|await|bash|cat|cd|const|cp|do|done|echo|else|exit|export|fi|for|from|function|hc|head|if|import|kill|less|let|local|mkdir|mktemp|mv|printf|read|rm|sed|set|sh|sleep|source|tail|test|then|touch|trap|true|unset|wait|while)$/;

export function describeCommand(command: string) {
  // Quoted text and heredocs can hold anything, including other commands.
  const bare = command.slice(0, 8192).replace(/<<-?\s*(['"]?)(\w+)\1[\s\S]*?\n\s*\2\b/g, " ")
    .replace(/'[^']*'|"(?:\\.|[^"\\])*"/g, "_");
  const calls = bare.split(/&&|\|\||[;\n|]/).map(call => call.trim().replace(/\s+/g, " ")
    .replace(/^(?:(?:\w+=\S*|sudo|time|env|exec|nohup|command|timeout(?: -\S+)* \S+) )+/, "")
    .replace(/^git (?:-[cC] \S+ )+/, "git "));
  const known = COMMANDS.find(([pattern]) => calls.some(call => pattern.test(call)));
  if (known) return known[1];
  for (const call of calls) {
    const path = /^(?:cat|sed|head|tail|less|nl|bat) (?:.* )?([\w@~.+/-]*[/.][\w@~.+/-]*)$/.exec(call)?.[1];
    if (path) return `Reading ${shortPath(path)}`;
  }
  const program = calls.map(call => /^[\w~./][\w@~.+/-]*(?= |$)/.exec(call)?.[0].split("/").at(-1) ?? "").find(word => word && !PLUMBING.test(word));
  return `Running ${program ?? "a command"}`;
}

// Codex wraps commands in a script. Only their string literals are commands.
function scriptCommands(script: string) {
  return Array.from(script.matchAll(/`((?:\\.|[^`\\])*)`|\bcmd\s*:\s*"((?:\\.|[^"\\])*)"|\bcmd\s*:\s*'((?:\\.|[^'\\])*)'/g),
    match => match[1] ?? match[2] ?? match[3] ?? "").join("\n");
}

function onShell(input: string, args: Record<string, unknown>) {
  if (typeof args.description === "string" && args.description.trim()) return args.description;
  const given = args.cmd ?? args.command ?? args.CommandLine;
  if (Array.isArray(given)) return describeCommand(String(given.at(-1) ?? ""));
  if (typeof given === "string") return describeCommand(given);
  if (!/\btools\.|\bload\(/.test(input)) return describeCommand(input);
  const commands = scriptCommands(input);
  if (commands) return describeCommand(commands);
  return input.includes("tools.web__run") ? "Searching the web" : undefined;
}

// What a tool call works on, in plain words. Undefined for waiting and bookkeeping.
// Commands never show their arguments, which can hold credentials.
export function describeStep(name: string, input: string): string | undefined {
  if (typeof name !== "string" || !/^[\w.-]+$/.test(name) || typeof input !== "string") return;
  const tool = name.replace(/^functions\./, "").replace(/^mcp__(?:.*__)?/, "");
  const patch = patchText(input);
  if (patch) return onPatch(patch);
  const args = parse(input);
  switch (tool.toLowerCase()) {
    case "read": case "read_file": case "view_file": return onFile("Reading", args);
    case "write": case "write_file": case "write_to_file": return onFile("Writing", args);
    case "edit": case "multiedit": case "notebookedit": case "edit_file": case "apply_patch":
    case "replace_file_content": case "multi_replace_file_content": return onFile("Editing", args);
    case "grep": case "glob": case "find": case "ls": case "grep_search": case "list_dir": return "Searching the code";
    case "web_search": case "websearch": case "search_web": return "Searching the web";
    case "webfetch": case "web_fetch": case "fetch_content": case "read_url_content": return "Reading a web page";
    case "todowrite": case "todo": case "update_plan": case "taskcreate": case "taskupdate": return "Updating its plan";
    case "task": case "agent": case "subagent": case "spawn_agent": case "delegate": return "Working with a helper";
    case "askuserquestion": case "ask_user": case "request_user_input":
    case "request_user_input_async": return "Asking you a question";
    case "wait": case "sleep": case "write_stdin": case "compress": case "bashoutput": case "taskget": case "tasklist":
    case "send_message": case "list_agent_models": case "decompress": case "search_context": case "get_search_content": return;
    case "bash": case "shell": case "shell_command": case "local_shell": case "exec": case "exec_command":
    case "run_command": return onShell(input, args);
    default: return `Using ${tool.replace(/[_.-]+/g, " ").trim()}`;
  }
}
