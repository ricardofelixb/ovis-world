import { expect, test } from "bun:test";
import { hcPreviews } from "../../src/hc/preview";
import { connectHc } from "../../src/hc/client";
import { fakeHc, rpc } from "../fake-hc";
import { HcRoster, type Terminal } from "../../src/hc/roster";
import { emptyWorld, reduce } from "../../src/model";

const agent = (address: string, status: Terminal["status"]): Terminal => ({
  address, status, state: "live", created_ms: 123, cwd: "/tmp", argv: ["pi"], turn: 2,
});

async function withPreview(run: (fixture: {
  read: (pane?: string) => Promise<void>; frames: Record<string, unknown>[];
  screen: (text: string) => void; dropDuringRead: () => void;
  transcript: (text: string, changed?: "binding" | "turn") => void;
  calls: { method: string; params: unknown }[];
}) => Promise<void>) {
  let model = emptyWorld();
  const roster = new HcRoster("local", "Local", event => { model = reduce(model, event).model; });
  roster.start({ seq: 0, terminals: [
    agent("remote/t1", { state: "done", msg: "Status fallback\nhere ghp_secret" }),
    { ...agent("remote/t2", { state: "working", title: "Checking the map\nhttps://u:pass@host", msg: "Reading the legend" }), status_ms: 1720000123456 },
    { ...agent("remote/t3", { state: "working" }), status_ms: 1720000234567 },
    { ...agent("remote/t4", { state: "done" }), labels: { "alma.session": "pi:id:desk-session" } },
    { ...agent("remote/t5", { state: "working" }), labels: { "alma.session": "pi:id:desk-session" } },
  ] }, [{ name: "remote", state: "connected" }]);
  let text = "", drop = false, transcript = "", changed: "binding" | "turn" | undefined;
  const hc = await fakeHc({ onCall({ method, id }, peer) {
    if (method === "machine.exec") {
      const terminal = "remote/t4";
      if (changed === "binding") roster.apply({ seq: 1, type: "restarted", terminal,
        data: { ...agent(terminal, { state: "done" }), created_ms: 456 } });
      if (changed === "turn") roster.apply({ seq: 1, type: "turn", terminal, data: { turn: 3, state: "done" } });
      peer.write(rpc(id, { code: transcript ? 0 : 1, truncated: false, timed_out: false,
        stdout: Buffer.from(transcript).toString("base64"), stderr: "" }));
      return true;
    }
    if (method !== "terminal.read") return;
    if (drop) roster.updateMachines([{ name: "remote", state: "unreachable" }]);
    peer.write(rpc(id, { text, how: "screen", complete: true }));
    return true;
  } });
  const owner = new AbortController();
  try {
    const client = await connectHc({ kind: "socket", path: hc.path }, owner.signal);
    const frames: Record<string, unknown>[] = [];
    const preview = hcPreviews(() => ({ client, roster }), frame => frames.push(frame), owner.signal, () => model);
    await run({ read: (pane = "t1") => preview({ id: "read", agent_key: `conv:hc:remote:${pane}` }), frames,
      calls: hc.calls, screen: value => { text = value; }, dropDuringRead: () => { drop = true; },
      transcript: (value, change) => { transcript = value; changed = change; } });
  } finally {
    owner.abort();
    await hc.close();
  }
}

test("read one visible screen from the chosen machine; never return credential lines", () => withPreview(async f => {
  f.screen("❯ How do the dials work?\n● The dials work.\nHere is ghp_not_a_real_secret\n-----BEGIN PRIVATE KEY-----\nhttps://user:password@example.invalid\n⎿ Tool closed\n─────\n❯\n─────");
  await f.read();
  expect(f.frames.at(-1)).toMatchObject({ type: "desk.preview", prompt: "How do the dials work?", text: "The dials work.",
    final: true, conversation: expect.any(String) });
  expect(f.calls.filter(c => c.method === "terminal.read")).toEqual([expect.objectContaining({ params: { terminal: "remote/t1", lines: 0 } })]);
  f.screen("╭─────╮\n│ >   │\n╰─────╯");
  await f.read();
  expect(f.frames.at(-1)?.text).toBe("Status fallback");
}));

test("work includes the current request, note, elapsed time, and distinct recent steps", () => withPreview(async f => {
  f.screen("› Find the trail\n• Checking the map\n⎿ Ignore ghp_secret\n✓ Located the legend\n─────\n›\n─────");
  await f.read("t2");
  expect(f.frames.at(-1)).toMatchObject({ prompt: "Find the trail", text: "Reading the legend",
    work: { since: 1720000123456, steps: ["Checking the map", "Reading the legend", "Located the legend"] } });
  f.screen("> Find the trail\n○ Opened the map\nThe trail starts here.\n⎿ Read the sign\n─────\n>\n─────");
  await f.read("t3");
  expect(f.frames.at(-1)).toMatchObject({ prompt: "Find the trail", text: "The trail starts here.",
    work: { since: 1720000234567, steps: ["Opened the map", "Read the sign"] } });
}));

const piRow = (role: string, content: unknown[]) => JSON.stringify({ type: "message", timestamp: "2026-08-20T10:00:00Z", message: { role, content } });
const piText = (body: string) => ({ type: "text", text: body });
const piProse = piRow("user", [piText("Check the dials")]) + "\n";

test("prefer a verified transcript for final and live previews, then fall back to the visible screen", () => withPreview(async f => {
  f.screen("› Check the dials\n• The screen is ready.\n› Draft\n  gpt-5.5 · ~/project\n  ← for key hints");
  f.transcript(piProse + piRow("assistant", [piText("The transcript is ready.\n```ts\nraw()\n```")]));
  await f.read("t4");
  expect(f.frames.at(-1)).toMatchObject({ prompt: "Check the dials", text: "The transcript is ready.", final: true });
  expect(f.calls.find(c => c.method === "machine.exec")?.params).toMatchObject({ on: "remote" });
  expect(f.calls.some(c => c.method === "terminal.read")).toBe(false);
  f.transcript(piProse + piRow("assistant", [piText("Reading the dials now."), { type: "toolCall", name: "read", arguments: { path: "src/dial.ts" } }]));
  await f.read("t5");
  expect(f.frames.at(-1)).toMatchObject({ prompt: "Check the dials", text: "Reading the dials now.", command: "Read file",
    work: { steps: ["Reading src/dial.ts"], since: Date.parse("2026-08-20T10:00:00Z") } });
  f.transcript("");
  await f.read("t4");
  expect(f.frames.at(-1)).toMatchObject({ text: "The screen is ready.", final: true });
}));

test.each(["binding", "turn"] as const)("discards a transcript when the %s changes during the preview read", change => withPreview(async f => {
  f.transcript(piProse + piRow("assistant", [piText("Wrong turn.")]), change);
  await f.read("t4");
  expect(f.frames.at(-1)).toMatchObject({ command: "", text: "" });
  expect(f.frames.at(-1)?.final).toBeUndefined();
  expect(f.calls.map(c => c.method)).toContain("machine.exec");
  expect(f.calls.map(c => c.method)).not.toContain("terminal.read");
}));

test("disconnection clears a pending preview", () => withPreview(async f => {
  f.dropDuringRead();
  await f.read();
  expect(f.frames.at(-1)).toMatchObject({ text: "" });
  expect(f.frames.at(-1)?.final).toBeFalsy();
}));
