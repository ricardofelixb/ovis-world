// Mirrors Ovis a422cfa0d, apps/web/src/fork/office/Pet.tsx (speciesOf, moodOf)
// and apps/web/src/fork/office/piPets.tsx (PROVIDER_PETS).
export type Species = "herald" | "crab" | "bot" | "penguin" | "arch" | "sheep";
export type Mood = "stab" | "angry" | "happy" | "content";

const providers = new Map<string, Species>([
  ["openai", "bot"], ["openai-codex", "bot"],
  ["anthropic", "crab"], ["claude-bridge", "crab"],
  ["google", "arch"], ["google-gemini-cli", "arch"], ["google-antigravity", "arch"], ["antigravity", "arch"],
]);

export function speciesOf(agent: string | null, provider?: string): Species {
  const name = agent?.toLowerCase() ?? "";
  if (name === "pi") return providers.get(provider ?? "") ?? "sheep";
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
