import type { Terminal } from "./roster";

export const agents = [
  { kind: "claude", label: "Claude Code", command: "claude", apps: ["claude", "claude-code"] },
  { kind: "codex", label: "Codex", command: "codex", apps: ["codex"] },
  { kind: "pi", label: "Pi", command: "pi", apps: ["pi"] },
  { kind: "opencode", label: "OpenCode", command: "opencode", apps: ["opencode"] },
  { kind: "agy", label: "Antigravity", command: "agy", apps: ["agy", "antigravity"] },
  { kind: "grok", label: "Grok Build", command: "grok", apps: ["grok", "grok-build"] },
  { kind: "omp", label: "Oh My Pi", command: "omp", apps: ["omp"] },
  { kind: "omo", label: "OmO", command: "omo", apps: ["omo"] },
  { kind: "letta", label: "Letta Code", command: "letta", apps: ["letta", "letta-code"] },
  { kind: "droid", label: "Droid", command: "droid", apps: ["droid"] },
  { kind: "dsh-tui", label: "DeepSeek Harness", command: "dsh-tui", apps: ["dsh-tui"] },
  { kind: "qwen", label: "Qwen Code", command: "qwen", apps: ["qwen", "qwen-code"] },
  { kind: "prime-agent", label: "Prime Agent", command: "prime-agent", apps: ["prime-agent"] },
  { kind: "hermes", label: "Hermes", command: "hermes", apps: ["hermes"] },
];

function executable(value?: string) {
  return value?.split(/[\\/]/).at(-1)?.toLowerCase().replace(/\.(?:exe|cmd|bat)$/, "");
}

function scriptName(argv: readonly string[]) {
  const runtime = executable(argv[0]);
  if (!runtime || !/^(?:node|bun|python[\d.]*)$/.test(runtime)) return;
  let entry = runtime === "bun" && argv[1] === "run" ? 2 : 1;
  if (argv[entry] === "--") entry++;
  const script = argv[entry];
  // Do not mistake flags, inline code or arguments to interpreter options for an entry point.
  if (script && !script.startsWith("-")) return script.split(/[\\/]/).at(-1)?.toLowerCase();
}

export function agentKind({ status, records, foreground, argv }: Terminal): string | null {
  const reports = [status, ...Object.values(records ?? {})].filter(report => report != null);
  const app = reports[0]?.app?.toLowerCase();
  const reporting = app && agents.find(agent => agent.apps.includes(app));
  if (reporting) return reporting.kind;
  const front = foreground?.argv ?? argv;
  const commands = [executable(front[0]), executable(foreground?.name), scriptName(front)];
  for (const command of commands) {
    const known = agents.find(agent => agent.command === command);
    if (known) return known.kind;
  }
  if (!reports.length) return null;
  return app && /^[a-z0-9][a-z0-9_.-]{0,63}$/.test(app) ? app : "agent";
}

export function agentLabel(kind: string) {
  return agents.find(agent => agent.kind === kind)?.label ?? (kind === "agent" ? "Agent" : kind);
}
