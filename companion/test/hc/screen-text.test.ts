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

test("unbordered Codex composer, footer, code and diffs stay out of the answer", () => {
  const screen = ["› Update the dials", "", "• The dials now turn smoothly.", "  ```ts", "  const raw = true;", "  ```",
    "      const indented = true;", "  diff --git a/dials.ts b/dials.ts", "  --- a/dials.ts", "  +++ b/dials.ts",
    "  @@ -1 +1 @@", "   unchanged code", "  -remove()", "  +add()", "", "  Try them again.", "",
    "› Ask Codex to do anything", "  gpt-5.5 high · 85% context left · ~/project", "  ← for key hints", ""].join("\n");
  expect(lastPrompt(screen)).toBe("Update the dials");
  expect(lastAnswer(screen)).toBe("The dials now turn smoothly.\n\nTry them again.");
});

test("fallback never shows shell invocations or spinners as prose or steps", () => {
  const screen = "› Check the dials\n• Looking at the dials now.\n• Ran bash -lc 'ls -la'\n⎿ /tmp/dials\n• Working... (3s • esc to interrupt)\n›";
  expect(lastAnswer(screen)).toBe("Looking at the dials now.");
  expect(recentSteps(screen)).toEqual(["Searching the code"]);
});

test("Antigravity maps parenthesized invocations to clean steps, never raw commands", () => {
  const screen = ["› Check the dials", "• The dial is moving now.",
    "▸ Running (bun -e 'console.log(123)')", "▸ Running(sh -c 'bun test')", "▸ echo stuff && run-tool",
    "▸ Started: bun -e log(secret)", "▸ Started: sh -c run-tool", "▸ run-tool | filter", '▸ run-tool "private-argument"',
    "▸ run-tool 'private-argument'", "▸ `run-tool`", "✓ Finished checking", "›"].join("\n");
  expect(recentSteps(screen)).toEqual(["Running a script", "Running tests", "Finished checking"]);
  expect(lastAnswer(screen)).toBe("The dial is moving now.");
});

test("fallback keeps natural progress prose and ignores tool markers inside code", () => {
  const screen = "› Check the dials\n• Running the tests now.\n  ```text\n  ▸ raw tool output\n  ⎿ /bin/bash --private=raw-argument\n  ```\n• Ran /bin/bash -lc 'bun test --private=raw-argument'\n›";
  expect(lastAnswer(screen)).toBe("Running the tests now.");
  expect(recentSteps(screen)).toEqual(["Running tests"]);
});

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
  expect(lastAnswer(`● Old answer.\n❯ Look around${tool}`)).toBe("");
  expect(lastAnswer(`❯ Look around\n⎿ ${passwordOnly}\n${input}`)).toBe("");
});

test("extract and cap the latest visible prompt and three recent clean steps", () => {
  const request = "x".repeat(199), step = "s".repeat(79);
  const screen = `> Earlier request\n› ${request}🌿\n○ Too old\n▸ Loading\n⎿ ${step}🌿\n✓ Finished reading\n⎿ ${passwordOnly}\n╭─────╮\n│ › Draft goes here │\n╰─────╯`;
  expect(lastPrompt(screen)).toBe(request);
  expect(lastPrompt(`❯ ${passwordOnly}\n─────\n❯`)).toBe("");
  expect(recentSteps(screen)).toEqual(["Too old", step, "Finished reading"]);
  expect(recentSteps(screen, 1)).toEqual(["Finished reading"]);
  expect(recentSteps(screen, 0)).toEqual([]);
});

test("drop the prompt box and cap the answer without splitting an emoji", () => {
  expect(lastAnswer("╭─────╮\n│ >   │\n╰─────╯")).toBe("");
  expect(lastAnswer(`• ${"x".repeat(519)}🌿\n─────`)).toBe("x".repeat(519));
});
