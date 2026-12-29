import { expect, test } from "bun:test";
import { lastAnswer, lastPrompt, recentSteps, statusText } from "../../src/hc/screen-text";

for (const [harness, expected] of [
  ["pi", "The lantern is lit.\n\nTake the east path."],
  ["antigravity", "The moon is quiet tonight."],
  ["claude", "Three seeds sprouted."],
  ["codex", "The pond is clear."],
] as const) {
  test(`${harness}: extract the last visible answer`, async () => {
    const screen = await Bun.file(import.meta.dir + `/screens/${harness}.txt`).text();
    expect(lastAnswer(screen)).toBe(expected);
    expect(lastAnswer(screen, "Look around")).toBe(expected);
    expect(lastAnswer(screen, "not on screen")).toBe("");
  });
}

const passwordOnly = "redis://:example-password@localhost:6379/0";

test("redact a password-only URL from a screen answer", () => {
  expect(lastAnswer(`● Connected.\nDiagnostic: ${passwordOnly}\n─────`)).toBe("Connected.");
});

test("redact a password-only URL from a status message", () => {
  expect(statusText(`Connected.\nDiagnostic: ${passwordOnly}`)).toBe("Connected.");
});

test("recover the last prose past tool chrome without crossing the latest prompt", () => {
  const input = "─────\n❯\n─────";
  const tool = `\n─────\n⎿ Read the map\n✓ ${passwordOnly}\n\n${input}`;
  expect(lastAnswer(`❯ Look around\nThe trail is open.${tool}`)).toBe("The trail is open.");
  expect(lastAnswer(`❯ Look around\nThe trail is open.${tool}`, "Look around")).toBe("The trail is open.");
  expect(lastAnswer(`● Old answer.\n❯ Look around${tool}`)).toBe("Read the map");
  expect(lastAnswer(`❯ Look around\n⎿ ${passwordOnly}\n${input}`)).toBe("");
});

test("extract and cap the latest visible prompt and three recent clean steps", () => {
  const request = "x".repeat(199), step = "s".repeat(79);
  const screen = `> Earlier request\n› ${request}🌿\n○ Too old\n▸ Loading\n⏺ ${step}🌿\n✓ Finished reading\n⎿ ${passwordOnly}\n╭─────╮\n│ › Draft goes here │\n╰─────╯`;
  expect(lastPrompt(screen)).toBe(request);
  expect(lastPrompt(`❯ ${passwordOnly}\n─────\n❯`)).toBe("");
  expect(recentSteps(screen)).toEqual(["Loading", step, "Finished reading"]);
  expect(recentSteps(screen, 1)).toEqual(["Finished reading"]);
  expect(recentSteps(screen, 0)).toEqual([]);
});

test("drop the prompt box and cap the answer without splitting an emoji", () => {
  expect(lastAnswer("╭─────╮\n│ >   │\n╰─────╯")).toBe("");
  expect(lastAnswer(`• ${"x".repeat(519)}🌿\n─────`)).toBe("x".repeat(519));
});
