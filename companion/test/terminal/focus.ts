import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fakeHc, frame, rpc } from "../fake-hc";
import { testProfile } from "../profile";
import { until } from "../voice/fake-engine";
import type { AgentRecord, MachineRecord } from "../../src/model";
import type { ScreenFrame } from "../../src/terminal/screen";

type Frame = ScreenFrame
  | { type: "world.snapshot"; agents: Record<string, AgentRecord>; machines: Record<string, MachineRecord> }
  | { type: "terminal.state"; ready: boolean; input_id: string }
  | { type: "desk.terminal.status"; message: string }
  | { type: "image.end"; clip_id: number; error: string }
  | { type: "heartbeat" };

const root = await mkdtemp(join(tmpdir(), "world-focus-"));
const binary = join(root, "companion");
const terminal = { address: "t1", created_ms: 1, state: "live", pid: 10, argv: ["pi"], cwd: root, cols: 200, rows: 120 };
const agent_key = "conv:local:t1";
type Attach = { observe: boolean; cols: number; rows: number; resize_notifications?: boolean };
const attaches: Attach[] = [];
let observer: ((cols: number, rows: number, text: string) => void) | undefined;
const host = await fakeHc({ terminals: [terminal], onCall(req, peer) {
  if (req.method !== "terminal.attach") return;
  const params = req.params as Attach;
  attaches.push(params);
  const channel = attaches.length + 1;
  if (params.observe) {
    const paint = (cols: number, rows: number, text: string) => Buffer.concat([
      frame(channel, 3, Buffer.from([cols, 0, rows, 0])), frame(channel, 0, `\x18\x1b[2J\x1b[H${text}`),
    ]);
    observer = (cols, rows, text) => { peer.write(paint(cols, rows, text)); };
    peer.write(Buffer.concat([rpc(req.id, { channel, terminal, resize_notifications: true }),
      attaches.length === 1 ? paint(200, 120, "Observatory") : paint(100, 30, "Released")]));
  } else peer.write(Buffer.concat([rpc(req.id, { channel, terminal }), frame(channel, 0, "Seated")]));
  return true;
} });
try {
  const build = Bun.spawn(["bun", "build", "src/main.ts", "--compile", "--env=disable", "--no-compile-autoload-dotenv",
    "--no-compile-autoload-bunfig", "--outfile", binary], { cwd: "companion" });
  assert.equal(await build.exited, 0);
  const child = Bun.spawn([binary], { cwd: root, env: { ...testProfile(root), HC_SOCKET: host.path }, stdout: "pipe" });
  try {
    const { value } = await child.stdout.getReader().read();
    const [, , port, token] = new TextDecoder().decode(value).trim().split(" ");
    const ws = new WebSocket(`ws://127.0.0.1:${port}`);
    const send = (msg: object) => ws.send(JSON.stringify({ v: 1, ...msg }));
    ws.onopen = () => send({ type: "hello", protocol: "ovis-world-ipc", major: 1, minor: 0, game_version: "dev", token });
    const frames: Frame[] = [];
    ws.onmessage = ({ data }) => {
      const msg = JSON.parse(data) as Frame;
      if (msg.type === "heartbeat") send({ type: "heartbeat" });
      else frames.push(msg);
    };
    const grid = (cols: number, rows: number, fixed: boolean, text: string) => until(() => frames.some(f =>
      f.type === "desk.terminal.grid" && f.agent_key === agent_key && f.cols === cols && f.rows === rows &&
      Boolean(f.fixed) === fixed && f.runs[0]?.[0]?.[1] === text));
    await until(() => frames.some(f => f.type === "world.snapshot" && f.agents[agent_key]?.capabilities.view && f.machines.local?.drive));
    send({ type: "focus.set", agent_key });
    await grid(200, 120, true, "Observatory");
    send({ type: "terminal.begin", agent_key, cols: 100, rows: 30 });
    send({ type: "terminal.resize", agent_key, cols: 100, rows: 30 });
    await grid(100, 30, false, "Seated");
    await until(() => frames.some(f => f.type === "terminal.state" && f.ready));
    const grant = frames.find(f => f.type === "terminal.state" && f.ready);
    assert(grant?.type === "terminal.state" && grant.input_id);
    const { input_id } = grant;
    const clip_id = 4;
    send({ type: "image.begin", agent_key, input_id, clip_id });
    const png = Buffer.from("89504e470d0a1a0a", "hex");
    ws.send(Buffer.concat([Buffer.from([1, 0, 0, 0, clip_id, 0, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0]), png]));
    await until(() => frames.some(f => f.type === "image.end" && f.clip_id === clip_id && f.error));
    // The same grant must still accept keys after the unsupported paste ends.
    const enter = { type: "terminal.key", agent_key, input_id, key: "Enter", text: "", shift: false, ctrl: false, alt: false };
    send({ ...enter, input_id: "stale" });
    send({ ...enter, key: "", text: "hello" });
    send(enter);
    send({ type: "terminal.resize", agent_key, cols: 160, rows: 50 });
    send({ type: "terminal.resize", agent_key, cols: 100, rows: 30 });
    send({ type: "terminal.end", agent_key });
    send(enter);
    await grid(100, 30, true, "Released");
    assert(frames.some(f => f.type === "terminal.state" && f.ready === false && f.input_id === ""));
    assert(observer);
    observer(90, 25, "Another viewer");
    await grid(90, 25, true, "Another viewer");
    assert.deepEqual(attaches.map(({ observe, cols, rows, resize_notifications }) => [observe, cols, rows, resize_notifications]),
      [[true, 200, 120, true], [false, 100, 30, undefined], [true, 200, 120, true]]);
    assert.deepEqual(host.controls.filter(f => f.kind === 0).map(f => [f.channel, f.payload.toString()]), [[3, "hello"], [3, "\r"]]);
    assert.deepEqual(host.controls.filter(f => f.kind === 3).map(f => [f.channel, ...f.payload]), [[3, 160, 0, 50, 0], [3, 100, 0, 30, 0]]);
    host.notify({ method: "event", params: { seq: 1, type: "finished", terminal: terminal.address, data: { reason: "exited" } } });
    await until(() => frames.some(f => f.type === "desk.terminal.status" && f.message === "Terminal closed"));
    await until(() => host.controls.filter(f => f.kind === 2).length === 3);
    assert(host.controls.every(f => f.channel === 3 || f.kind === 1 || f.kind === 2));
    console.log("Compiled companion: watch 200x120, sit, type, resize and return to passive watching");
    send({ type: "bye" });
    assert.equal(await child.exited, 0);
  } finally {
    if (child.exitCode === null) child.kill();
    await child.exited;
  }
} finally {
  await host.close();
  await rm(root, { recursive: true });
}
