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
  calls: { method: string; params: unknown }[];
}) => Promise<void>) {
  let model = emptyWorld();
  const roster = new HcRoster("local", "Local", event => { model = reduce(model, event, { readOnly: true }).model; });
  roster.start({ seq: 0, terminals: [
    agent("remote/t1", { state: "done", msg: "Status fallback\nhere ghp_secret" }),
    agent("remote/t2", { state: "working", title: "Checking the map\nhttps://u:pass@host" }),
  ] }, [{ name: "remote", state: "connected" }]);
  let text = "", drop = false;
  const hc = await fakeHc({ onCall({ method, id }, peer) {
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
    await run({ read: (pane = "t1") => preview({ id: "read", agent_key: `conv:remote:${pane}` }), frames,
      calls: hc.calls, screen: value => { text = value; }, dropDuringRead: () => { drop = true; } });
  } finally {
    owner.abort();
    await hc.close();
  }
}

test("read one visible screen from the chosen machine; never return credential lines", () => withPreview(async f => {
  f.screen("● The dials work.\nHere is ghp_not_a_real_secret\n-----BEGIN PRIVATE KEY-----\nhttps://user:password@example.invalid\n─────");
  await f.read();
  expect(f.frames.at(-1)).toMatchObject({ type: "desk.preview", text: "The dials work.", final: true, conversation: expect.any(String) });
  expect(f.calls.filter(c => c.method === "terminal.read")).toEqual([expect.objectContaining({ params: { terminal: "remote/t1", lines: 0 } })]);
  f.screen("╭─────╮\n│ >   │\n╰─────╯");
  await f.read();
  expect(f.frames.at(-1)?.text).toBe("Status fallback");
}));

test("work uses clean status, never screen text; disconnection clears a pending preview", () => withPreview(async f => {
  f.screen("● Old answer\n─────");
  await f.read("t2");
  expect(f.frames.at(-1)).toMatchObject({ text: "", work: { steps: ["Checking the map"] } });
  f.dropDuringRead();
  await f.read();
  expect(f.frames.at(-1)).toMatchObject({ text: "" });
  expect(f.frames.at(-1)?.final).toBeFalsy();
}));
