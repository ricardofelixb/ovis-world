import { expect, test } from "bun:test";
import { startIpc } from "../../src/ipc/server";

function dial(port: number, token: string, major = 1) {
  const ws = new WebSocket(`ws://127.0.0.1:${port}`);
  const messages: string[] = [];
  ws.onopen = () => ws.send(JSON.stringify({ v: 1, type: "hello", protocol: "ovis-world-ipc", major, minor: 0, game_version: "test", token }));
  ws.onmessage = e => messages.push(JSON.parse(String(e.data)).type);
  const closed = new Promise<void>(resolve => { ws.onclose = () => resolve(); });
  return { ws, messages, closed };
}

test("only the first authenticated v1 peer can open the host, resync and shut down", async () => {
  let opens = 0, closes = 0;
  const server = startIpc((send, signal) => {
    opens++;
    signal.onabort = () => closes++;
    return () => send({ type: "world.snapshot", rev: 0, agents: {}, machines: {} });
  });
  expect(server.hostname).toBe("127.0.0.1");
  expect(server.token).toMatch(/^[0-9a-f]{64}$/);
  const wrong = dial(server.port, "bad");
  await wrong.closed;
  expect(wrong.messages).toEqual([]);
  expect(opens).toBe(0);
  const game = dial(server.port, server.token);
  await Bun.sleep(50);
  expect(game.messages).toEqual(["welcome"]);
  const replay = dial(server.port, server.token);
  await replay.closed;
  expect(replay.messages).toEqual([]);
  game.ws.send('{"v":1,"type":"world.resync"}');
  await Bun.sleep(1050);
  expect(game.messages).toEqual(["welcome", "world.snapshot", "heartbeat"]);
  game.ws.send('{"v":1,"type":"bye"}');
  expect(await server.closed).toBe("bye");
  expect([opens, closes]).toEqual([1, 1]);
});

test("only focused, complete native commands reach the input path; binary clips stay capped at 300s", async () => {
  const actions: unknown[] = [];
  const server = startIpc(() => () => {}, undefined, undefined, msg => actions.push(msg));
  const { ws, messages, closed } = dial(server.port, server.token);
  while (!messages.length) await Bun.sleep(2);
  const send = (type: string, data = {}) => ws.send(JSON.stringify({ v: 1, agent_key: "a", type, ...data }));
  const fields = { key: "Enter", input_id: "id", text: "", shift: true, ctrl: false, alt: false };
  send("terminal.begin");
  send("focus.set");
  send("terminal.begin", { agent_key: "b" });
  send("terminal.begin");
  send("terminal.begin", { cols: 120 });
  send("terminal.begin", { rows: 40 });
  send("terminal.begin", { cols: 0, rows: 40 });
  send("terminal.begin", { cols: 120, rows: null });
  send("terminal.begin", { cols: 500, rows: 101 });
  send("terminal.begin", { cols: 120, rows: 40 });
  send("terminal.key", { ...fields, shift: 1 });
  send("terminal.key", { ...fields, text: null });
  send("terminal.key", fields);
  const wheel = { input_id: "id", delta: 1, col: 10, row: 5, shift: false, ctrl: false, alt: false };
  send("terminal.wheel", { ...wheel, delta: 0 });
  send("terminal.wheel", { ...wheel, delta: 21 });
  send("terminal.wheel", { ...wheel, delta: -21 });
  send("terminal.wheel", { ...wheel, col: -1 });
  send("terminal.wheel", { ...wheel, input_id: "" });
  send("terminal.wheel", { ...wheel, alt: 1 });
  send("terminal.wheel", wheel);
  send("terminal.scroll", { lines: -0.5 });
  send("terminal.scroll", { lines: 0 });
  send("terminal.resize", { agent_key: "b", cols: 120, rows: 40 });
  send("terminal.resize", { cols: 0, rows: 40 });
  send("terminal.resize", { cols: 1001, rows: 40 });
  send("terminal.resize", { cols: 120.5, rows: 40 });
  send("terminal.resize", { cols: 120, rows: 0 });
  send("terminal.resize", { cols: 120, rows: 501 });
  send("terminal.resize", { cols: 500, rows: 101 });
  send("terminal.resize", { cols: 120, rows: 40 });
  send("voice.begin", { clip_id: 2 ** 32, input_id: "id" });
  send("voice.begin", { clip_id: 2 });
  send("voice.begin", { clip_id: 2, input_id: "id" });
  send("terminal.end");
  send("focus.set", { agent_key: null });
  send("terminal.key", fields);
  send("terminal.resize", { cols: 120, rows: 40 });
  send("send.confirmed", { text: "obsolete" });
  const header = await Bun.file(import.meta.dir + "/../voice/ready.wav").bytes();
  const makeClip = (pcmBytes: number) => {
    const packet = Buffer.alloc(60 + pcmBytes);
    packet.set(header.subarray(0, 44), 16);
    packet.writeUInt32LE(1); packet.writeUInt32LE(2, 4); packet.writeUInt32LE(1, 12);
    packet.writeUInt32LE(packet.length - 24, 20); packet.writeUInt32LE(pcmBytes, 56);
    return packet;
  };
  ws.send(makeClip(300 * 32000));
  ws.send(makeClip(300 * 32000 + 2));
  await closed;
  expect(actions).toEqual([
    expect.objectContaining({ type: "terminal.begin" }),
    expect.objectContaining({ type: "terminal.begin", cols: 120, rows: 40 }),
    ...["terminal.key", "terminal.wheel", "terminal.scroll", "terminal.resize", "voice.begin", "terminal.end", "voice.clip"].map(type => expect.objectContaining({ type })),
  ]);
});

test("focused image clips accept up to 16 MiB of PNG, alongside WAV, and reject bad magic or overflow", async () => {
  const limit = 16 * 1024 * 1024;
  for (const size of [limit, limit + 1]) {
    const actions: unknown[] = [];
    const server = startIpc(() => () => {}, undefined, undefined, msg => {
      actions.push(msg.type === "image.paste" ? [msg.type, msg.id, msg.png.length, msg.png[0]] : msg.type);
    });
    const { ws, messages, closed } = dial(server.port, server.token);
    while (!messages.length) await Bun.sleep(2);
    const begin = { v: 1, type: "image.begin", agent_key: "a", input_id: "grant", clip_id: 42 };
    ws.send(JSON.stringify(begin));
    ws.send(JSON.stringify({ v: 1, type: "focus.set", agent_key: "a" }));
    for (const fields of [{ agent_key: "b" }, { input_id: "" }, { clip_id: -1 }, { clip_id: 2 ** 32 }, {}]) {
      ws.send(JSON.stringify({ ...begin, ...fields }));
    }
    const wav = await Bun.file(import.meta.dir + "/../voice/ready.wav").bytes();
    ws.send(Buffer.concat([Buffer.from("01000000030000000000000001000000", "hex"), wav]));
    const packet = Buffer.alloc(16 + size);
    packet.write("010000002a000000000000000400000089504e470d0a1a0a", "hex");
    ws.send(packet);
    if (size === limit) {
      ws.send(JSON.stringify({ v: 1, type: "image.cancel", clip_id: 42 }));
      const bad = packet.subarray(0, 24);
      bad[23] = 0;
      ws.send(bad);
    }
    await closed;
    expect(actions).toEqual(size === limit ? ["image.begin", "voice.clip", ["image.paste", 42, limit, 137], "image.cancel"]
      : ["image.begin", "voice.clip"]);
  }
});

test("major mismatch reports incompatible without opening Ovis", async () => {
  let opened = false;
  const server = startIpc(() => { opened = true; return () => {}; });
  const game = dial(server.port, server.token, 2);
  await game.closed;
  expect(game.messages).toEqual(["incompatible"]);
  expect(opened).toBe(false);
});

test("seen.share accepts unfocused keys and enforces focus match while seated", async () => {
  const shared: [string, unknown][] = [];
  const server = startIpc(() => () => {}, undefined, (key, finish) => shared.push([key, finish]));
  const { ws, messages, closed } = dial(server.port, server.token);
  while (!messages.length) await Bun.sleep(2);
  const finish = { pc: "sky", pane: "p", epoch: "e", id: 1 };
  ws.send(JSON.stringify({ v: 1, type: "seen.share", agent_key: "", finish }));
  ws.send(JSON.stringify({ v: 1, type: "seen.share", agent_key: "a", finish }));
  ws.send(JSON.stringify({ v: 1, type: "focus.set", agent_key: "b" }));
  ws.send(JSON.stringify({ v: 1, type: "seen.share", agent_key: "a", finish }));
  ws.send(JSON.stringify({ v: 1, type: "seen.share", agent_key: "b", finish }));
  ws.send(JSON.stringify({ v: 1, type: "focus.set", agent_key: null }));
  ws.send(JSON.stringify({ v: 1, type: "seen.share", agent_key: "c", finish }));
  ws.send(JSON.stringify({ v: 1, type: "bye" }));
  await closed;
  expect(shared).toEqual([["a", finish], ["b", finish], ["c", finish]]);
});

test("PR watches and bare voices requests reach their own handlers", async () => {
  const watches: unknown[] = [];
  const asked: unknown[] = [];
  const none = undefined;
  const server = startIpc(() => () => {}, none, none, none, none, none, none,
    msg => watches.push(msg), msg => asked.push(msg.type));
  const { ws, messages, closed } = dial(server.port, server.token);
  while (!messages.length) await Bun.sleep(2);
  const send = (type: string, data = {}) => ws.send(JSON.stringify({ v: 1, type, ...data }));
  send("prs.watch", { rooms: [] });
  send("voices.install", { url: "https://example.com/engine" });
  send("voices.status");
  for (const type of ["voices.install", "voices.cancel", "voices.remove", "bye"]) send(type);
  await closed;
  expect(watches).toEqual([{ v: 1, type: "prs.watch", rooms: [] }]);
  expect(asked).toEqual(["voices.install", "voices.cancel", "voices.remove"]);
});

test("only the focused terminal's agent can open a file", async () => {
  const requests: unknown[] = [];
  const none = undefined;
  const server = startIpc(() => () => {}, none, none, none, none, none, none, none, none, msg => requests.push(msg));
  const { ws, messages, closed } = dial(server.port, server.token);
  while (!messages.length) await Bun.sleep(2);
  const send = (type: string, data = {}) => ws.send(JSON.stringify({ v: 1, type, ...data }));
  const file = { stream_id: 1, agent_key: "a", path: "/a.png" };
  send("file.open", file);
  send("focus.set", { agent_key: "a" });
  send("file.open", { ...file, agent_key: "b" });
  send("file.open", { ...file, stream_id: -1 });
  send("file.read", { stream_id: "1" });
  send("file.open", file);
  send("file.read", { stream_id: 1 });
  send("focus.set", { agent_key: null });
  send("file.close", { stream_id: 1 });
  send("bye");
  await closed;
  expect(requests).toEqual([{ v: 1, type: "file.open", ...file }, { v: 1, type: "file.read", stream_id: 1 }, { v: 1, type: "file.close", stream_id: 1 }]);
});

test("broadcast.begin only accepts unfocused valid unique targets up to 12", async () => {
  const actions: unknown[] = [];
  const server = startIpc(() => () => {}, undefined, undefined, msg => actions.push(msg));
  const { ws, messages, closed } = dial(server.port, server.token);
  while (!messages.length) await Bun.sleep(2);
  const stamp = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
  const send = (data: Record<string, unknown>) => ws.send(JSON.stringify({ v: 1, type: "broadcast.begin", clip_id: 1, ...data }));
  const validTargets = [{ agent_key: "a", stamp }, { agent_key: "b", stamp }];
  send({ targets: [] });
  send({ targets: Array.from({ length: 13 }, (_, i) => ({ agent_key: `a-${i}`, stamp })) });
  send({ targets: [{ agent_key: "a", stamp }, { agent_key: "a", stamp }] });
  send({ targets: [{ agent_key: "", stamp }] });
  send({ targets: [{ agent_key: "a", stamp: "bad" }] });
  send({ targets: [{ agent_key: "a", stamp, extra: 1 }] });
  send({ targets: validTargets, extra: 1 });
  send({ clip_id: -1, targets: validTargets });
  send({ targets: validTargets });
  ws.send(JSON.stringify({ v: 1, type: "focus.set", agent_key: "a" }));
  send({ clip_id: 2, targets: validTargets });
  ws.send(JSON.stringify({ v: 1, type: "bye" }));
  await closed;
  expect(actions).toEqual([{ v: 1, type: "broadcast.begin", clip_id: 1, targets: validTargets }]);
});

test("broadcast.drop only accepts unfocused valid clip and agent_key", async () => {
  const actions: unknown[] = [];
  const server = startIpc(() => () => {}, undefined, undefined, msg => actions.push(msg));
  const { ws, messages, closed } = dial(server.port, server.token);
  while (!messages.length) await Bun.sleep(2);
  const send = (data: Record<string, unknown>) => ws.send(JSON.stringify({ v: 1, type: "broadcast.drop", clip_id: 1, agent_key: "a", ...data }));
  send({ agent_key: "" });
  send({ clip_id: -1 });
  send({ extra: 1 });
  send({});
  ws.send(JSON.stringify({ v: 1, type: "focus.set", agent_key: "a" }));
  send({ clip_id: 2 });
  ws.send(JSON.stringify({ v: 1, type: "bye" }));
  await closed;
  expect(actions).toEqual([{ v: 1, type: "broadcast.drop", clip_id: 1, agent_key: "a" }]);
});
