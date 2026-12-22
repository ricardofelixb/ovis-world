import { expect, test } from "bun:test";
import { describeStep } from "../../src/ovis/steps";

const patch = (...files: string[]) => `*** Begin Patch\n${files.map(f => `*** Update File: ${f}\n@@\n-a\n+b\n`).join("")}*** End Patch`;

test.each([
  ["Read", '{"file_path":"/home/me/app/src/main.ts"}', "Reading src/main.ts"],
  ["mcp__custom-tools__read", '{"path":"README.md","limit":20}', "Reading README.md"],
  ["view_file", '{"AbsolutePath":"C:\\\\app\\\\src\\\\main.ts"}', "Reading src/main.ts"],
  ["Read", "{}", "Reading a file"],
  ["Write", JSON.stringify({ path: "a/b/c.ts", content: "x".repeat(20_000) }), "Writing b/c.ts"],
  ["functions.apply_patch", patch("game/core/menu.gd"), "Editing core/menu.gd"],
  ["exec", `await tools.apply_patch(${JSON.stringify(patch("a/one.ts", "b/two.ts", "three.ts"))})`, "Editing a/one.ts and 2 more"],
  ["Grep", '{"pattern":"private"}', "Searching the code"],
  ["web_search", "private", "Searching the web"],
  ["TodoWrite", "{}", "Updating its plan"],
  ["delegate", "{}", "Working with a helper"],
  ["mcp__linear__list_issues", "{}", "Using list issues"],
  ["wait", "{}", undefined],
  ["Tool output", "private", undefined],
] as const)("%s says what it works on", (name, input, step) => {
  expect(describeStep(name, input)).toBe(step);
});

test.each([
  ["cd /private && FOO=\"a b\" timeout 20 bun test private", "Running tests"],
  ["tools/godot-test.sh game/tests/private", "Running tests"],
  ["npm run build", "Building"],
  ["bun install --frozen-lockfile", "Installing dependencies"],
  ["bunx tsc --noEmit", "Checking the code"],
  ["git add -A && git commit -m 'run; bun test'", "Committing changes"],
  ["git -C /private push -u origin private", "Pushing changes"],
  ["git status --short; git diff", "Reviewing changes"],
  ["gh pr checks 12 --watch", "Checking CI"],
  ["gh pr view 12", "Working on a pull request"],
  ["rg -n private src | head -20", "Searching the code"],
  ["sed -n '1,80p' game/core/menu.gd", "Reading core/menu.gd"],
  ["python3 - <<'PY'\nbun test\nPY", "Running a script"],
  ["curl -H 'Authorization: private' https://private", "Making a web request"],
  ["set -e; /opt/bin/orchestrate --token private", "Running orchestrate"],
  ["cd /private && echo private", "Running a command"],
])("commands become plain words without arguments: %s", (command, step) => {
  expect(describeStep("Bash", JSON.stringify({ command }))).toBe(step);
  expect(describeStep("bash", command)).toBe(step);
});

test("commands use the agent's own description, argv arrays and Codex scripts", () => {
  expect(describeStep("Bash", '{"command":"private","description":"Check the seating rules"}')).toBe("Check the seating rules");
  expect(describeStep("shell", '{"command":["bash","-lc","bun test"]}')).toBe("Running tests");
  expect(describeStep("exec", "text(await tools.exec_command({cmd:`git diff ${load('wt')}`}))")).toBe("Reviewing changes");
  expect(describeStep("exec", "await eval(load('cmd'))(`rg private`)")).toBe("Searching the code");
  expect(describeStep("exec", 'text(await tools.exec_command({cmd:"bun test"}))')).toBe("Running tests");
  expect(describeStep("exec", "text(await tools.web__run({q:private}))")).toBe("Searching the web");
  expect(describeStep("exec", "await eval(load('poll'))(1140)")).toBeUndefined();
  expect(describeStep("exec", 'text(await tools.write_stdin({session_id:1,chars:""}))')).toBeUndefined();
});
