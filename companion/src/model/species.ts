// Character identity follows the harness, not its model provider.
export type Species = "herald" | "crab" | "bot" | "pi" | "penguin" | "arch" | "sheep";
export type Mood = "stab" | "angry" | "happy" | "content";

export function speciesOf(agent: string | null, _provider?: string): Species {
  const name = agent?.toLowerCase() ?? "";
  if (name === "pi") return "pi";
  if (name.includes("hermes")) return "herald";
  if (name.includes("claude")) return "crab";
  if (name.includes("codex")) return "bot";
  if (name.includes("opencode")) return "penguin";
  if (name.includes("antigravity") || name === "agy") return "arch";
  return "sheep";
}

export function moodOf(status: string): Mood {
  return status === "working" ? "stab" : status === "blocked" ? "angry" : status === "done" ? "happy" : "content";
}
