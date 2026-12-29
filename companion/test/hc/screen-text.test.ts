import { expect, test } from "bun:test";
import { lastAnswer, statusText } from "../../src/hc/screen-text";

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

test("drop the prompt box and cap the answer without splitting an emoji", () => {
  expect(lastAnswer("╭─────╮\n│ >   │\n╰─────╯")).toBe("");
  expect(lastAnswer(`• ${"x".repeat(519)}🌿\n─────`)).toBe("x".repeat(519));
});
