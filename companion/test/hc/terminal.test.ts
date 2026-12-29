import { expect, test } from "bun:test";
import type { Socket } from "node:net";
import { setTimeout as delay } from "node:timers/promises";
import { connectHc } from "../../src/hc/client";
import { HcRoster, type Terminal } from "../../src/hc/roster";
import { hcDesk } from "../../src/hc/terminal";
import { emptyWorld, reduce } from "../../src/model";
import { focusedTerminal } from "../../src/terminal/focus";
import type { CompactRun } from "../../src/terminal/screen";
import { fakeHc, frame, rpc, type Request } from "../fake-hc";
import { until } from "../voice/fake-engine";

const key = "conv:local:t1";
const fixture: Terminal = { address: "t1", state: "live", pid: 12, created_ms: 1, cwd: "/scratch", argv: ["pi"], cols: 200, rows: 120 };
const gridBytes = (cols: number, rows: number) => Buffer.from([cols & 255, cols >> 8, rows & 255, rows >> 8]);

async function desk(term = fixture, machines: { name: string; state: string }[] = []) {
  const attaches: { req: Request; peer: Socket }[] = [];
  const fake = await fakeHc({ onCall(req, peer) {
    if (req.method !== "terminal.attach") return;
    attaches.push({ req, peer });
    return true;
  } });
  const client = await connectHc({ kind: "socket", path: fake.path }, AbortSignal.timeout(9000));
  const frames: { type: string; [k: string]: unknown }[] = [];
  let world = emptyWorld();
  const roster = new HcRoster("local", "Scratch", ev => {
    world = reduce(world, ev, { readOnly: true }).model;
    focus(world);
  });
  const focus = focusedTerminal(hcDesk(() => ({ client, roster })), f => frames.push(f), () => false);
  roster.start({ seq: 0, terminals: [term] }, machines);
  focus(world, term.address.includes("/") ? `conv:${term.address.replace("/", ":")}` : key);
  async function reply(index: number, confirmation: boolean, ...paint: Buffer[]) {
    await until(() => attaches[index]);
    const { req, peer } = attaches[index]!;
    peer.write(Buffer.concat([rpc(req.id, { channel: index + 2, resize_notifications: confirmation, terminal: term }), ...paint]));
    return req.params;
  }
  const grid = (cols: number, rows: number, fixed: boolean, text: string) => frames.find(f =>
    f.type === "desk.terminal.grid" && f.cols === cols && f.rows === rows && Boolean(f.fixed) === fixed &&
    (f.runs as CompactRun[][]).some(row => row.map(([, text]) => text).join("").includes(text)));
  const data = () => fake.controls.filter(f => f.kind === 0).map(f => f.payload.toString());
  const begin = (cols?: number, rows?: number) => focus.action(cols && rows ?
    { type: "terminal.begin", agent_key: key, cols, rows } : { type: "terminal.begin", agent_key: key });
  const resize = (cols: number, rows: number) => focus.action({ type: "terminal.resize", agent_key: key, cols, rows });
  const end = () => focus.action({ type: "terminal.end", agent_key: key });
  const press = (input_id: string, keyName: string, text = "") => focus.action({ type: "terminal.key", agent_key: key,
    input_id, key: keyName, text, ctrl: false, shift: false, alt: false });
  return { fake, client, attaches, frames, roster, focus, reply, grid, data, begin, resize, end, press,
    blur: () => focus(world, null), async close() { focus.dispose(); client.close(); await fake.close(); } };
}

test("a passive desk applies split resize and paint in order and sends only credit and close", async () => {
  const d = await desk();
  try {
    const bytes = Buffer.from("Watching🐑");
    const resize = frame(2, 3, gridBytes(200, 120));
    expect(await d.reply(0, true, resize.subarray(0, 7))).toMatchObject({ terminal: "t1", cols: 200, rows: 120, observe: true, resize_notifications: true });
    expect(d.fake.calls[0]!.params).toMatchObject({ resize_notifications: true });
    const peer = d.attaches[0]!.peer;
    peer.write(Buffer.concat([resize.subarray(7), frame(2, 0, bytes.subarray(0, -2)), frame(2, 0, bytes.subarray(-2))]));
    await until(() => d.grid(200, 120, true, "Watching🐑"), 300);
    peer.write(Buffer.concat([frame(2, 3, gridBytes(100, 30)), frame(2, 0, "\x18\x1b[2J\x1b[HSmaller")]));
    await until(() => d.grid(100, 30, true, "Smaller"));
    d.resize(99, 44);
    d.press("no-grant", "Enter");
    d.blur();
    await until(() => d.fake.controls.some(f => f.kind === 2));
    expect(d.fake.controls.map(f => f.kind)).toEqual([1, 1, 1, 2]);
    expect(d.fake.controls.slice(0, 2).map(f => f.payload.readUInt32LE())).toEqual([bytes.length - 4, 4]);
  } finally { await d.close(); }
});

test("a relay without resize notifications closes without painting, crediting or retrying active", async () => {
  const d = await desk();
  try {
    await d.reply(0, false, frame(2, 0, "should not paint"));
    await until(() => d.fake.controls.length);
    expect(d.fake.controls.map(f => f.kind)).toEqual([2]);
    expect(d.frames).toContainEqual(expect.objectContaining({ type: "desk.terminal.status", message: expect.stringContaining("resize notifications") }));
    expect(d.frames.some(f => f.type === "desk.terminal.grid")).toBe(false);
    expect(d.attaches).toHaveLength(1);
  } finally { await d.close(); }
});

test("observation retries a dropped stream once, waits through lost, and reports exit", async () => {
  const d = await desk({ ...fixture, keep: true });
  try {
    await d.reply(0, true, frame(2, 2, ""));
    await d.reply(1, true, frame(3, 2, '{"reason":"signaled"}'));
    d.roster.apply({ seq: 1, type: "lost", terminal: "t1", data: { reason: "signaled" } });
    await delay(1050);
    expect(d.attaches).toHaveLength(2);
    d.roster.apply({ seq: 2, type: "restarted", terminal: "t1", data: fixture });
    await d.reply(2, true, frame(4, 3, gridBytes(60, 20)), frame(4, 0, "Back"));
    await until(() => d.grid(60, 20, true, "Back"));
    d.attaches[2]!.peer.write(frame(4, 2, '{"reason":"exited","exit_code":0}'));
    await until(() => d.frames.some(f => f.type === "desk.terminal.status" && f.message === "Terminal closed"));
  } finally { await d.close(); }
}, 8000);

test("an initially oversized desk starts watching after its grid becomes supported", async () => {
  const d = await desk({ ...fixture, cols: 420, rows: 132 });
  try {
    await d.client.call("machine.list", {});
    expect(d.attaches).toHaveLength(0);
    d.roster.apply({ seq: 1, type: "size", terminal: "t1", data: { cols: 90, rows: 25 } });
    expect(await d.reply(0, true, frame(2, 3, gridBytes(90, 25)), frame(2, 0, "Fits again")))
      .toMatchObject({ observe: true, cols: 90, rows: 25 });
    await until(() => d.grid(90, 25, true, "Fits again"));
  } finally { await d.close(); }
}, 8000);

test("a rejected seat returns to passive watching without granting input", async () => {
  const d = await desk();
  try {
    await d.reply(0, true, frame(2, 3, gridBytes(200, 120)), frame(2, 0, "Before"));
    await until(() => d.grid(200, 120, true, "Before"));
    d.begin(100, 30);
    d.resize(160, 50);
    await until(() => d.attaches[1]);
    const { req, peer } = d.attaches[1]!;
    peer.write(frame(0, 0, JSON.stringify({ jsonrpc: "2.0", id: req.id,
      error: { code: -32000, message: "unavailable", data: { kind: "unavailable" } } })));
    await until(() => d.frames.some(f => f.type === "terminal.state" && f.ready === false));
    d.end();
    expect(await d.reply(2, true, frame(4, 3, gridBytes(200, 120)), frame(4, 0, "Back to watching")))
      .toMatchObject({ observe: true, resize_notifications: true });
    await until(() => d.grid(200, 120, true, "Back to watching"));
    expect(d.focus.inputId(key)).toBeUndefined();
    expect(d.fake.controls.every(f => f.kind === 1 || f.kind === 2)).toBeTrue();
  } finally { await d.close(); }
}, 8000);

test("an offline remote desk sends no attach", async () => {
  const d = await desk({ ...fixture, address: "away/t1" }, [{ name: "away", state: "disconnected" }]);
  try {
    await d.client.call("machine.list", {});
    expect(d.attaches).toEqual([]);
  } finally { await d.close(); }
});

test("seating sends only changed grids and current human input, then follows another viewer", async () => {
  const d = await desk();
  try {
    await d.reply(0, true, frame(2, 3, gridBytes(200, 120)), frame(2, 0, "Observe"));
    await until(() => d.grid(200, 120, true, "Observe"));
    d.begin(100, 30);
    d.resize(100, 30);
    expect(await d.reply(1, false, frame(3, 0, "\x1b[?1000h\x1b[?1006hPanel"))).toMatchObject({ terminal: "t1", observe: false, cols: 100, rows: 30 });
    await until(() => d.grid(100, 30, false, "Panel"));
    const id = d.focus.inputId(key)!;
    expect(id).toBeTruthy();
    d.press("stale", "Enter");
    d.press(id, "", "hello");
    d.press(id, "Enter");
    d.focus.action({ type: "terminal.wheel", agent_key: key, input_id: id, delta: 1, col: 1, row: 1,
      ctrl: false, shift: false, alt: false });
    expect(await d.focus.insert(key, id, "draft", new AbortController().signal)).toBeTrue();
    expect(await d.focus.insert(key, id, "draft\n", new AbortController().signal)).toBeFalse();
    d.resize(300, 50);
    d.resize(300, 50);
    d.roster.apply({ seq: 1, type: "size", terminal: "t1", data: { cols: 90, rows: 25 } });
    d.resize(100, 30);
    d.end();
    d.press(id, "Enter");
    expect(d.focus.inputId(key)).toBeUndefined();
    await d.reply(2, true, frame(4, 3, gridBytes(90, 25)), frame(4, 0, "Other viewer"));
    await until(() => d.grid(90, 25, true, "Other viewer"));
    expect(d.data()).toEqual(["hello", "\r", expect.stringMatching(/^\x1b\[<64;/), "draft"]);
    expect(d.fake.controls.filter(f => f.kind === 3).map(f => [f.channel, [...f.payload]])).toEqual([
      [3, [44, 1, 50, 0]], [3, [100, 0, 30, 0]],
    ]);
    expect(d.fake.controls.every(f => f.channel === 3 || f.kind === 1 || f.kind === 2)).toBeTrue();
  } finally { await d.close(); }
});

test("pending resize keeps only its latest target, and late channels cannot take a revoked seat", async () => {
  const d = await desk();
  try {
    await d.reply(0, true, frame(2, 3, gridBytes(77, 23)), frame(2, 0, "Observed"));
    await until(() => d.grid(77, 23, true, "Observed"));
    d.begin();
    await until(() => d.attaches[1]);
    expect(d.attaches[1]!.req.params).toMatchObject({ observe: false, cols: 77, rows: 23 });
    d.resize(140, 40);
    d.resize(150, 45);
    d.end();
    await d.reply(1, false, frame(3, 0, "Revoked"));
    await d.reply(2, true, frame(4, 3, gridBytes(77, 23)), frame(4, 0, "Passive"));
    await until(() => d.grid(77, 23, true, "Passive"));
    expect(d.fake.controls.filter(f => f.channel === 3).map(f => f.kind)).toEqual([2]);
    expect(d.frames.some(f => f.ready || JSON.stringify(f.runs)?.includes("Revoked"))).toBeFalse();
    d.begin(100, 30);
    d.resize(140, 40);
    d.resize(150, 45);
    await d.reply(3, false, frame(5, 0, "Active"));
    await until(() => d.focus.inputId(key));
    await until(() => d.fake.controls.some(f => f.kind === 3));
    expect(d.fake.controls.filter(f => f.kind === 3).map(f => f.payload)).toEqual([gridBytes(150, 45)]);
    d.attaches[3]!.peer.write(frame(5, 2, ""));
    await until(() => !d.focus.inputId(key));
    expect(d.frames).toContainEqual(expect.objectContaining({ type: "terminal.state", ready: false, input_id: "" }));
  } finally { await d.close(); }
});
