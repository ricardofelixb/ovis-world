import { expect, test } from "bun:test";
import { chmod, mkdtempDisposable } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { testProfile } from "../profile";
import { fakeHc, frame, line, rpc } from "../fake-hc";
import { startFakeOvis } from "../fake-ovis";
import { until } from "../voice/fake-engine";
import { voiceHc } from "../voice/hc-fixture";
import type { Patch, WorldModel } from "../../src/model";

type Wire = { type: "welcome" | "heartbeat" } | { type: "link.state"; state: string }
  | ({ type: "world.snapshot" } & WorldModel) | ({ type: "world.patch" } & Patch)
  | { type: "terminal.state"; ready: boolean; input_id: string }
  | { type: "image.end" | "voice.end"; clip_id: number; error: string };

async function world(root: string, env: NodeJS.ProcessEnv = {}) {
  const child = Bun.spawn([process.execPath, `${import.meta.dir}/../../src/main.ts`], {
    env: { PATH: process.env.PATH, ...testProfile(root), ...env }, stdout: "pipe", stderr: "inherit", timeout: 15000,
  });
  const { value } = await child.stdout.getReader().read();
  const [, , port, token] = new TextDecoder().decode(value).trim().split(" ");
  const ws = new WebSocket(`ws://127.0.0.1:${port}`);
  const frames: Wire[] = [];
  const send = (type: string, data = {}) => ws.send(JSON.stringify({ v: 1, type, ...data }));
  ws.onopen = () => send("hello", { token, protocol: "ovis-world-ipc", major: 1, minor: 0, game_version: "test" });
  ws.onmessage = ({ data }) => {
    if (typeof data !== "string") return;
    const message: Wire = JSON.parse(data);
    if (message.type === "heartbeat") send("heartbeat");
    frames.push(message);
  };
  return { frames, send, binary: (packet: Buffer) => ws.send(packet), state: () => frames.findLast(f => f.type === "link.state")?.state,
    async [Symbol.asyncDispose]() {
      if (ws.readyState === WebSocket.OPEN) send("bye");
      else child.kill();
      await child.exited;
      ws.close();
    },
  };
}

const terminal = (address: string, command: string, created_ms = 100) => ({
  address, state: "live", created_ms, argv: [command], cwd: "/private/project",
});
const notice = (method: string, params: object) => ({ jsonrpc: "2.0", method, params });
const update = (seq: number, type: string, terminal: string, data: object) => notice("event", { seq, type, terminal, data });

test("no config: waits for a private core, streams patches and starts over on reconnect", async () => {
  await using dir = await mkdtempDisposable(join(tmpdir(), "world-hc-"));
  const { HC_SOCKET } = testProfile(dir.path);
  await using client = await world(dir.path, { HC_SOCKET });
  await until(() => client.state() === "herdr-core not found");
  const t7 = terminal("t7", "claude");
  let joins = 0;
  const hc = await fakeHc({ path: HC_SOCKET, machines: [{ name: "rohan", state: "connected" }], onCall({ id, method }, peer) {
    if (method !== "events.subscribe") return;
    const reconnect = ++joins > 1;
    peer.write(rpc(id, { channel: 1, seq: reconnect ? 0 : 20, terminals: [
      { ...t7, created_ms: reconnect ? 500 : 100 }, terminal("t9", "sleep"), terminal("rohan/t7", "pi"),
    ] }));
    return true;
  } });
  try {
    await until(() => client.state() === "connected");
    expect(client.frames[0]?.type).toBe("welcome");
    const joined = () => client.frames.findLast(f => f.type === "world.snapshot");
    const key = "conv:local:t7";
    expect(Object.keys(joined()?.agents ?? {})).toEqual([key, "conv:rohan:t7"]);
    expect(JSON.stringify(joined())).not.toContain("/private/");
    expect(hc.calls.map(c => c.method)).toEqual(["hello", "events.subscribe", "machine.list", "doc.get", "doc.get"]);
    expect(hc.calls[1]?.params).toEqual({});
    const patch = () => client.frames.findLast(f => f.type === "world.patch");
    const start = performance.now();
    const working = line(update(21, "status", "t7", { status: { state: "working", app: "claude" } }));
    const heartbeat = line(notice("heartbeat", { seq: 21 }));
    for (const peer of hc.peers) peer.write(Buffer.concat([frame(1, 0, working.subarray(0, 13)),
      frame(1, 0, Buffer.concat([working.subarray(13), heartbeat]))]));
    await until(() => patch()?.ops.some(op => op.key === key && op.op === "put" && op.value.attention === "working"));
    expect(performance.now() - start).toBeLessThan(100);
    hc.notify(notice("missed", { seq: 25, terminals: [t7] }));
    hc.notify(update(25, "finished", "t7", {}));
    await until(() => Object.keys(joined()?.agents ?? {}).length === 1);
    expect(joined()?.agents[key]).toBeDefined();
    for (const peer of hc.peers) peer.destroy();
    await until(() => client.state() === "reconnecting");
    const dimmed = patch()?.ops.find(op => op.key === key);
    expect(dimmed?.op === "put" && dimmed.value.freshness).toBe("stale");
    await until(() => client.state() === "connected");
    expect(joined()?.agents[key]?.terminalId).toBe("t7:500");
    expect(hc.calls.filter(c => c.method === "doc.get").map(c => c.params)).toEqual([0, 1, 2].flatMap(() => [
      { name: "herdr-app" }, { name: "herdr-app", on: "rohan" },
    ]));
    hc.notify(update(1, "finished", "t7", {}));
    await until(() => client.frames.some(f => f.type === "world.patch" && f.ops.some(op => op.key === key && op.op === "remove")));
  } finally { await hc.close(); }
}, 10000);

test("the hc companion wires a seated clipboard packet through the grant to the PTY", async () => {
  await using dir = await mkdtempDisposable(join(tmpdir(), "world-hc-image-"));
  const t = { ...terminal("t7", "pi"), cols: 80, rows: 24 };
  let channel = 1;
  const hc = await fakeHc({ terminals: [t], onCall({ method, id }, peer) {
    if (method === "terminal.attach") {
      const stream = ++channel;
      peer.write(Buffer.concat([rpc(id, { channel: stream, resize_notifications: true, terminal: t }),
        frame(stream, 3, Buffer.from([80, 0, 24, 0])), frame(stream, 0, "Ready")]));
      return true;
    }
    if (method === "terminal.put") {
      peer.write(rpc(id, { path: "/scratch/image.png", bytes: 8 }));
      return true;
    }
  } });
  try {
    await using client = await world(dir.path, { HC_SOCKET: hc.path });
    await until(() => client.state() === "connected");
    const agent_key = "conv:local:t7", clip_id = 1;
    client.send("focus.set", { agent_key });
    client.send("terminal.begin", { agent_key, cols: 80, rows: 24 });
    const grant = () => client.frames.findLast(f => f.type === "terminal.state" && f.ready);
    await until(grant);
    const input = grant();
    if (input?.type !== "terminal.state") throw new Error("Missing input grant");
    client.send("image.begin", { agent_key, clip_id, input_id: input.input_id });
    const packet = Buffer.alloc(24);
    packet.writeUInt32LE(1, 0);
    packet.writeUInt32LE(clip_id, 4);
    packet.writeUInt32LE(4, 12);
    packet.write("89504e470d0a1a0a", 16, "hex");
    client.binary(packet);
    client.binary(packet);
    const receipt = () => client.frames.find(f => f.type === "image.end");
    await until(receipt);
    expect(receipt()).toMatchObject({ clip_id, error: "" });
    expect(hc.calls.filter(c => c.method === "terminal.put").map(c => c.params)).toEqual([
      { terminal: t.address, name: "image.png", data: packet.subarray(16).toString("base64") },
    ]);
    await until(() => hc.controls.some(f => f.kind === 0));
    expect(hc.controls.filter(f => f.kind === 0).map(f => f.payload.toString())).toEqual(["@/scratch/image.png "]);
  } finally { await hc.close(); }
});

test("a delayed machine poll cannot undo a remote line loss", async () => {
  await using dir = await mkdtempDisposable(join(tmpdir(), "world-hc-machines-"));
  const stalePoll = Promise.withResolvers<() => void>();
  let lists = 0;
  const hc = await fakeHc({ terminals: [terminal("rohan/t7", "pi")], onCall({ id, method }, peer) {
    if (method !== "machine.list") return;
    const answer = (state: string) => peer.write(rpc(id, { machines: [{ name: "rohan", state }] }));
    if (++lists === 2) stalePoll.resolve(() => { answer("connected"); });
    else answer(lists === 1 ? "connected" : "unreachable");
    return true;
  } });
  try {
    await using client = await world(dir.path, { HC_SOCKET: hc.path });
    await until(() => client.state() === "connected");
    const replyToPoll = await stalePoll.promise;
    hc.notify(update(1, "removed", "rohan/t7", {}));
    await until(() => client.frames.some(f => f.type === "world.patch" && f.ops.some(op =>
      op.key === "conv:rohan:t7" && op.op === "put" && op.value.freshness === "stale")));
    expect(lists).toBe(3);
    const mark = client.frames.length;
    replyToPoll();
    hc.notify(update(2, "removed", "rohan/t9", {}));
    // The second removal queues behind its machine read before this creation.
    hc.notify(update(3, "created", "t9", terminal("t9", "claude")));
    await until(() => client.frames.slice(mark).some(f => f.type === "world.patch" && f.ops.some(op => op.key === "conv:local:t9")));
    expect(client.frames.slice(mark).filter(f => f.type === "world.patch").flatMap(f => f.ops).map(op => op.key))
      .not.toContain("conv:rohan:t7");
  } finally { await hc.close(); }
}, 9000);

test.skipIf(process.platform === "win32")("SSH uses literal args and neither failed SSH nor invalid config opens local hc", async () => {
  await using dir = await mkdtempDisposable(join(tmpdir(), "world-hc-ssh-"));
  const local = await fakeHc();
  const remote = await fakeHc({ terminals: [terminal("t7", "pi")] });
  const ssh = join(dir.path, "ssh"), config = join(dir.path, "ovis-world/config.json"), args = join(dir.path, "args.json");
  await Bun.write(ssh, `#!/bin/sh\nexec '${process.execPath}' '${dir.path}/relay.ts' "$@"\n`);
  await chmod(ssh, 0o700);
  await Bun.write(join(dir.path, "relay.ts"), `import { createConnection } from "node:net";
await Bun.write(process.env.TEST_ARGS!, JSON.stringify(process.argv.slice(2)));
if (process.env.TEST_FAIL) process.exit(1);
const peer = createConnection(process.env.TEST_REMOTE!);
process.stdin.pipe(peer); peer.pipe(process.stdout);
`);
  const env = { PATH: `${dir.path}:${process.env.PATH}`, HC_SOCKET: local.path, TEST_ARGS: args, TEST_REMOTE: remote.path };
  try {
    await Bun.write(config, JSON.stringify({ ssh: "build-box" }));
    {
      await using client = await world(dir.path, env);
      await until(() => client.state() === "connected");
      expect(await Bun.file(args).json()).toEqual(["-T", "-o", "BatchMode=yes", "build-box", "hc", "connect"]);
      expect(client.frames.findLast(f => f.type === "world.snapshot")?.agents["conv:build-box:t7"]).toBeDefined();
    }
    {
      await using client = await world(dir.path, { ...env, TEST_FAIL: "1" });
      await until(() => client.state() === "herdr-core not found");
    }
    for (const invalid of ['{"ssh":"-oBad"}', '{"ssh":']) {
      await Bun.write(config, invalid);
      await using client = await world(dir.path, env);
      await until(() => client.state() === "herdr-core not found");
    }
    expect(local.calls).toEqual([]);
  } finally { await local.close(); await remote.close(); }
}, 10000);

test.skipIf(process.platform === "win32")("legacy host settings cannot send a recording or credentials over HTTP", async () => {
  await using dir = await mkdtempDisposable(join(tmpdir(), "world-hc-legacy-"));
  const prompt = "Chart the southern sky";
  const hc = await voiceHc(dir.path, { prompt, answer: "Done." });
  let requests = 0;
  const sentinel = Bun.serve({ hostname: "127.0.0.1", port: 0, fetch() {
    requests++;
    return new Response("unexpected HTTP request", { status: 500 });
  } });
  try {
    await Bun.write(join(dir.path, "ovis-world/config.json"), JSON.stringify({
      url: sentinel.url.href, token_env: "OVIS_TOKEN", transcribe_via: "vps",
    }));
    await using client = await world(dir.path, { ...hc.env, OVIS_TOKEN: "sentinel-token" });
    await until(() => client.state() === "connected" || requests > 0);
    expect(requests).toBe(0);
    const agent_key = "conv:local:p1";
    client.send("focus.set", { agent_key });
    client.send("terminal.begin", { agent_key, cols: 80, rows: 24 });
    const grant = () => client.frames.findLast(f => f.type === "terminal.state" && f.ready);
    await until(grant);
    const input = grant();
    if (input?.type !== "terminal.state") throw new Error("Missing input grant");
    client.send("voice.begin", { agent_key, clip_id: 1, input_id: input.input_id });
    const wav = await Bun.file(join(import.meta.dir, "../voice/ready.wav")).bytes();
    const packet = Buffer.alloc(16 + wav.length);
    packet.writeUInt32LE(1);
    packet.writeUInt32LE(1, 4);
    packet.writeUInt32LE(1, 12);
    packet.set(wav, 16);
    client.binary(packet);
    const receipt = () => client.frames.find(f => f.type === "voice.end");
    await until(receipt);
    expect(receipt()).toMatchObject({ clip_id: 1, error: "" });
    expect(await hc.transcribed()).toBeTrue();
    expect(hc.controls.filter(f => f.kind === 0).map(f => f.payload.toString())).toEqual([prompt]);
    expect(requests).toBe(0);
  } finally { await sentinel.stop(true); await hc.close(); }
});

test("an Ovis URL keeps Ovis in charge, even with an SSH setting", async () => {
  await using dir = await mkdtempDisposable(join(tmpdir(), "world-hc-ovis-"));
  const hc = await fakeHc();
  const ovis = await startFakeOvis("night-shift");
  try {
    await Bun.write(join(dir.path, "ovis-world/config.json"), JSON.stringify({ url: ovis.url, ssh: "-invalid" }));
    await using client = await world(dir.path, { HC_SOCKET: hc.path });
    await until(() => client.state() === "connected");
    expect(client.frames.findLast(f => f.type === "world.snapshot")?.agents["conv:local:solar"]).toBeDefined();
    expect(hc.calls).toEqual([]);
  } finally { await hc.close(); await ovis.close(); }
});
