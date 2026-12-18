import { expect, test } from "bun:test";
import { emptyWorld, reduce } from "../../src/model";
import { moodOf, speciesOf } from "../../src/model/species";
import { machine, row } from "./roster";

test("Pixel Office matches program names first and only follows providers for Pi", () => {
  for (const [agent, species] of Object.entries({
    Hermes: "herald", "Claude Code": "crab", codex: "bot", OpenCode: "penguin",
    antigravity: "arch", agy: "arch", "not-agy": "sheep", other: "sheep",
  } as const)) expect(speciesOf(agent, "openai")).toBe(species);
  for (const [provider, species] of Object.entries({
    openai: "bot", "openai-codex": "bot", anthropic: "crab", "claude-bridge": "crab",
    google: "arch", "google-gemini-cli": "arch", "google-antigravity": "arch", antigravity: "arch", other: "sheep",
  } as const)) expect(speciesOf("pi", provider)).toBe(species);
  expect(speciesOf(null)).toBe("sheep");
  expect(speciesOf("pi")).toBe("sheep");
});

test("mood follows the displayed status, including updates", () => {
  for (const [word, mood] of Object.entries({
    working: "stab", blocked: "angry", done: "happy", idle: "content", unknown: "content",
  } as const)) expect(moodOf(word)).toBe(mood);
  const pi = row({ agent: "pi", provider: "anthropic", status: "done", turn: 1, labels: { "herdr.seen": "1" } });
  const { model } = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([pi])] });
  expect(model.agents["conv:local:orbit"]).toMatchObject({ species: "crab", mood: "content" });
  const result = reduce(model, { kind: "frame", machineId: "local", at: 1,
    frame: { type: "pane-status", pane_id: "p1", agent_status: "working" } });
  expect(result.model.agents["conv:local:orbit"]!.mood).toBe("stab");
});
