import { hasCredential } from "../model/credentials";
import { clipPreview } from "./prose";

const commands: [RegExp, string][] = [
  [/^(?:(?:bun|npm|pnpm|yarn|cargo|go|make|deno|swift) (?:run )?test|(?:npx |bunx |uv run |python3? -m )?(?:pytest|vitest|jest|playwright)|\S*\btest[\w-]*\.sh)\b/, "Running tests"],
  [/^(?:gh (?:pr checks|run))\b/, "Checking CI"],
  [/^(?:(?:bun|npm|pnpm|yarn|cargo|go|docker|swift) (?:run )?build|make|cmake|xcodebuild)\b/, "Building"],
  [/^(?:bun|npm|pnpm|yarn|pip3?|brew|cargo|uv) (?:install|add|sync|ci)\b/, "Installing dependencies"],
  [/^(?:(?:npx |bunx )?(?:tsc|eslint|oxlint|biome|ruff|mypy|shellcheck)|(?:bun|npm|pnpm|yarn) (?:run )?(?:lint|typecheck|check|format)|cargo (?:check|clippy|fmt))\b/, "Checking the code"],
  [/^git (?:diff|show|status|log|blame)\b/, "Reviewing changes"],
  [/^git (?:add|commit)\b/, "Committing changes"],
  [/^git\b/, "Working in git"],
  [/^gh\b/, "Checking GitHub"],
  [/^(?:rg|grep|find|fd|ls|tree)\b/, "Searching the code"],
  [/^(?:curl|wget)\b/, "Making a web request"],
  [/^(?:python3?|node|bun|deno|ruby)\b/, "Running a script"],
];

function fileStep(verb: string, path: unknown) {
  const name = typeof path === "string" && /^[\w@~.+/\\:-]+$/.test(path) && !hasCredential(path)
    ? path.split(/[\\/]/).filter(Boolean).slice(-2).join("/") : "";
  return clipPreview(`${verb} ${name || "a file"}`, 80);
}

export function describeCommand(command: string): [action: string, step: string] {
  const bare = command.slice(0, 8192).replace(/<<-?\s*(['"]?)(\w+)\1[\s\S]*?\n\s*\2\b/g, " ")
    .replace(/^(?:\S+\/)?(?:bash|sh|zsh) -\w*c\s+(['"])([\s\S]*)\1$/, "$2")
    .replace(/'[^']*'|"(?:\\.|[^"\\])*"/g, "_");
  const calls = bare.split(/&&|\|\||[;\n|]/).map(call => call.trim().replace(/\s+/g, " ")
    .replace(/^(?:(?:\w+=\S*|sudo|time|env|exec|command) )+/, "").replace(/^git (?:-[cC] \S+ )+/, "git "));
  const known = commands.find(([pattern]) => calls.some(call => pattern.test(call)));
  if (known) return [known[1], known[1]];
  for (const call of calls) {
    const path = /^(?:cat|sed|head|tail|less|nl|bat) (?:.* )?([\w@~.+/-]*[/.][\w@~.+/-]*)$/.exec(call)?.[1];
    if (path && !hasCredential(command)) return ["Read file", fileStep("Reading", path)];
  }
  return ["Running a command", "Running a command"];
}

export function describeStep(name: string, input: unknown): [action: string, step: string] | undefined {
  let args = input;
  if (typeof input === "string") {
    try { args = JSON.parse(input); } catch { /* Raw patch or shell command. */ }
  }
  const fields = args && typeof args === "object" ? args as Record<string, unknown> : {};
  const path = fields.file_path ?? fields.path ?? fields.AbsolutePath ?? fields.TargetFile ?? fields.Path ?? fields.notebook_path;
  switch (name.toLowerCase().replace(/^functions\./, "").replace(/^mcp__.*__/, "")) {
    case "read": case "read_file": case "view_file": return ["Read file", fileStep("Reading", path)];
    case "write": case "write_file": case "write_to_file": return ["Edit file", fileStep("Writing", path)];
    case "edit": case "multiedit": case "notebookedit": case "edit_file": case "apply_patch":
    case "replace_file_content": case "multi_replace_file_content": {
      const patch = typeof args === "string" ? args : fields.patch;
      const target = typeof patch === "string" ? /^\*\*\* (?:Add|Update|Delete) File: (.+)$/m.exec(patch)?.[1] : undefined;
      return ["Edit file", fileStep("Editing", path ?? target)];
    }
    case "bash": case "shell": case "shell_command": case "local_shell": case "exec": case "exec_command": case "run_command": {
      const given = fields.cmd ?? fields.command ?? fields.CommandLine ?? args;
      const command = Array.isArray(given) ? given.at(-1) : given;
      return describeCommand(typeof command === "string" ? command : "");
    }
    case "grep": case "glob": case "find": case "ls": case "grep_search": case "list_dir": return ["Search files", "Searching the code"];
    case "web_search": case "websearch": case "search_web": return ["Web search", "Searching the web"];
    case "webfetch": case "web_fetch": case "fetch_content": case "read_url_content": return ["Read web page", "Reading a web page"];
    case "todowrite": case "todo": case "update_plan": return ["Update plan", "Updating its plan"];
    case "task": case "agent": case "subagent": case "spawn_agent": case "delegate": return ["Use a helper", "Working with a helper"];
  }
}
