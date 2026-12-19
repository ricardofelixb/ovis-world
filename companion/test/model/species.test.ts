import { expect, test } from "bun:test";
import { emptyWorld, reduce } from "../../src/model";
import { moodOf, speciesOf } from "../../src/model/species";
import { machine, row } from "./roster";

test("Pixel Office picks the character by harness, regardless of provider", () => {
  for (const [agent, species] of Object.entries({
    Hermes: "herald", "Claude Code": "crab", codex: "bot", OpenCode: "penguin",
    antigravity: "arch", agy: "arch", "not-agy": "sheep", other: "sheep",
  } as const)) expect(speciesOf(agent, "openai")).toBe(species);
  for (const provider of ["openai", "openai-codex", "anthropic", "claude-bridge", "google", "antigravity", "other"]) {
    expect(speciesOf("pi", provider)).toBe("pi");
  }
  expect(speciesOf("pi")).toBe("pi");
  expect(speciesOf("Pi")).toBe("pi");
  expect(speciesOf(null)).toBe("sheep");
});

test("mood follows the displayed status, including updates", () => {
  for (const [word, mood] of Object.entries({
    working: "stab", blocked: "angry", done: "happy", idle: "content", unknown: "content",
  } as const)) expect(moodOf(word)).toBe(mood);
  const pi = row({ agent: "pi", provider: "anthropic", status: "done", turn: 1, labels: { "herdr.seen": "1" } });
  const { model } = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([pi])] });
  expect(model.agents["conv:local:orbit"]).toMatchObject({ species: "pi", mood: "content" });
  const result = reduce(model, { kind: "frame", machineId: "local", at: 1,
    frame: { type: "pane-status", pane_id: "p1", agent_status: "working" } });
  expect(result.model.agents["conv:local:orbit"]!.mood).toBe("stab");
});
