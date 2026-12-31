import { afterEach, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import type { ExecClient } from "../../src/hc/exec";
import type { Terminal } from "../../src/hc/roster";
import { parseTranscript, readTranscript } from "../../src/hc/transcript";

const stamp = "2026-08-20T10:00:00.000Z";
const prose = "The dial works.\n\n```sh\necho raw-code\n```\n    moreCode()\n\nhttps://example.test\n\nsrc/dial.ts\n\nhttps://bot:password@example.test\n\nSee the [guide](https://example.test/guide).";
const expected = "The dial works.\n\nSee the guide.";
const text = (text: string) => ({ type: "text", text });
const jsonl = (...rows: unknown[]) => rows.map(row => JSON.stringify(row)).join("\n");
const codex = (payload: unknown, type = "response_item") => ({ type, timestamp: stamp, payload });
const message = (role: string, body: string, phase?: string) => codex({ type: "message", role, phase,
  content: [{ type: role === "user" ? "input_text" : "output_text", text: body }] });

test("Codex keeps current commentary and three distinct step labels, then the final answer", () => {
  const rows = [message("user", "Old request"), message("assistant", "Old reply", "final_answer"),
    codex({ type: "task_started", started_at: Date.parse(stamp) / 1000 }, "event_msg"),
    message("user", "Check the dial"), message("assistant", "I found the sticking point.", "commentary"),
    codex({ type: "function_call", name: "exec_command", arguments: JSON.stringify({ cmd: "rg secret=do-not-show" }) }),
    codex({ type: "function_call", name: "exec_command", arguments: JSON.stringify({ cmd: "gh pr checks 10" }) }),
    codex({ type: "custom_tool_call", name: "apply_patch", input: "*** Update File: src/dial.ts\n+raw" }),
    codex({ type: "function_call", name: "exec_command", arguments: '{"cmd":"bun test --token private-value"}' }),
    codex({ type: "function_call", name: "exec_command", arguments: '{"cmd":"bun test different-argument"}' })];
  expect(parseTranscript("codex", `partial line\n${jsonl(...rows)}\n{"partial":`, true)).toEqual({
    prompt: "Check the dial", text: "I found the sticking point.", command: "Running tests",
    work: { since: Date.parse(stamp), steps: ["Checking CI", "Editing src/dial.ts", "Running tests"] },
  });
  expect(parseTranscript("codex", jsonl(...rows, message("assistant", prose, "final_answer")), false))
    .toEqual({ prompt: "Check the dial", text: expected, command: "Running tests" });
  expect(parseTranscript("codex", jsonl(...rows), false)?.text).toBe("");
});

test("a shell file read has a fixed action label and a short step label", () => {
  const tail = jsonl(message("user", "Check the dial"),
    codex({ type: "function_call", name: "exec_command", arguments: '{"cmd":"head -10 /repo/src/dial.ts"}' }));
  expect(parseTranscript("codex", tail, true)).toMatchObject({ command: "Read file", work: { steps: ["Reading src/dial.ts"] } });
});

test("a multiline credential is removed as a block, including its unmarked body", () => {
  const answer = "I removed the key.\n\n-----BEGIN OPENSSH PRIVATE KEY-----\nbase64-private-material\n-----END OPENSSH PRIVATE KEY-----\n\nRotate it before retrying.";
  const data = parseTranscript("codex", jsonl(message("user", "Check the key"), message("assistant", answer, "final_answer")), false);
  expect(data?.text).toBe("I removed the key.\n\nRotate it before retrying.");
});

test.each(["claude", "pi"] as const)("%s ignores tool results and reasoning, and reads prose and named steps", kind => {
  const row = (role: string, content: unknown[], done = false) => ({ type: kind === "pi" ? "message" : role, timestamp: stamp,
    message: { role, content, ...(kind === "pi" ? { stopReason: done ? "stop" : "toolUse" } : { stop_reason: done ? "end_turn" : "tool_use" }) } });
  const call = kind === "pi" ? { type: "toolCall", name: "read", arguments: { path: "/repo/src/dial.ts" } }
    : { type: "tool_use", name: "Read", input: { file_path: "/repo/src/dial.ts" } };
  const rows = [row("user", [text("Check the dial")]), row("assistant", [text("I am checking the dial."), call]),
    row(kind === "pi" ? "toolResult" : "user", [{ type: "tool_result", content: "private output" }])];
  expect(parseTranscript(kind, jsonl(...rows), true)).toEqual({ prompt: "Check the dial", text: "I am checking the dial.",
    command: "Read file", work: { since: Date.parse(stamp), steps: ["Reading src/dial.ts"] } });
  expect(parseTranscript(kind, jsonl(...rows, row("assistant", [{ type: "thinking", thinking: "private reasoning" }, text(prose)], true)), false))
    .toEqual({ prompt: "Check the dial", text: expected, command: "Read file" });
});

test("a bounded Claude tail can carry commentary, steps and a final answer without the user record", () => {
  const prompt = { type: "user", message: { role: "user", content: "Check the dial" } };
  const reply = (content: unknown[], stop_reason: string) => ({ type: "assistant", message: { role: "assistant", content, stop_reason } });
  const output = { type: "user", message: { role: "user", content: [{ type: "tool_result", content: "x".repeat(262144) }] } };
  const note = reply([text("I am checking the dial."), { type: "tool_use", name: "Read", input: { file_path: "/repo/src/dial.ts" } }], "tool_use");
  const tail = jsonl(prompt, output, note, reply([text(prose)], "end_turn")).slice(-262144);
  expect(tail).not.toContain("Check the dial");
  expect(parseTranscript("claude", tail, false)).toEqual({ prompt: "", text: expected, command: "Read file" });
  expect(parseTranscript("claude", tail, true)).toMatchObject({ prompt: "", text: "I am checking the dial.",
    work: { steps: ["Reading src/dial.ts"] } });
  expect(parseTranscript("claude", jsonl(output), false)).toBeUndefined();
});

test("Antigravity uses planner output and named steps, never thinking or raw arguments", () => {
  const row = (type: string, fields: object) => ({ type, created_at: stamp, ...fields });
  const rows = [row("USER_INPUT", { content: "Check the dial" }),
    row("PLANNER_RESPONSE", { content: "I'll tune the dial.", thinking: "private reasoning",
      tool_calls: [{ name: "run_command", args: { CommandLine: "export TOKEN=secret; rg dial" } },
        { name: "replace_file_content", args: { TargetFile: "/repo/src/dial.ts" } }] }),
    row("PLANNER_RESPONSE", { thinking: "private reasoning" })];
  expect(parseTranscript("agy", jsonl(...rows), true)).toEqual({ prompt: "Check the dial", text: "I'll tune the dial.",
    command: "Edit file", work: { since: Date.parse(stamp), steps: ["Searching the code", "Editing src/dial.ts"] } });
  expect(parseTranscript("agy", jsonl(...rows, row("PLANNER_RESPONSE", { content: prose })), false))
    .toEqual({ prompt: "Check the dial", text: expected, command: "Edit file" });
});

const sandboxes: string[] = [];
afterEach(() => { for (const dir of sandboxes.splice(0)) rmSync(dir, { recursive: true, force: true }); });

test("one read-only probe uses the requested machine and exact session ID, not the newest transcript", async () => {
  const home = mkdtempSync(join(tmpdir(), "hc-transcript-"));
  sandboxes.push(home);
  const put = (name: string, body: string) => {
    const path = join(home, name);
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, body);
  };
  const dir = ".codex/sessions/2026/08/20";
  put(`${dir}/rollout-2026-08-20T10-00-00-exact-id.jsonl`, jsonl(message("user", "Check it"), message("assistant", "The dial works.", "final_answer")));
  put(`${dir}/rollout-2026-08-20T10-00-01-unrelated-id.jsonl`, jsonl(message("user", "Other session"), message("assistant", "Wrong reply.", "final_answer")));
  let calls = 0;
  const client = { async call(method: string, params: { argv: string[]; on?: string; timeout: number }) {
    calls++;
    expect(method).toBe("machine.exec");
    expect(params.on).toBe("remote");
    expect(params.timeout).toBeLessThanOrEqual(2);
    const [exe, ...args] = params.argv;
    const result = spawnSync(exe!, args, { env: { ...process.env, HOME: home } });
    return { code: result.status, stdout: result.stdout?.toString("base64"), stderr: result.stderr?.toString("base64"),
      timed_out: false, truncated: false };
  } } as ExecClient;
  const terminal: Terminal = { address: "remote:pane", cwd: "/repo", created_ms: 1, state: "live", argv: ["codex"] };
  const signal = new AbortController().signal;
  expect(await readTranscript(client, "remote", terminal, "codex", false, signal)).toBeUndefined();
  expect(calls).toBe(0);
  expect(await readTranscript(client, "remote", { ...terminal, labels: { "alma.session": "claude:id:exact-id" } }, "codex", false, signal)).toBeUndefined();
  expect(await readTranscript(client, "remote", { ...terminal, labels: { "alma.session": "codex:id:exact-id" } }, "codex", false, signal))
    .toEqual({ prompt: "Check it", text: "The dial works.", command: "" });
  expect(calls).toBe(1);
  expect(await readTranscript(client, "remote", { ...terminal, argv: ["codex", "--resume", "missing-id"] }, "codex", false, signal)).toBeUndefined();
  expect(calls).toBe(2);
});
