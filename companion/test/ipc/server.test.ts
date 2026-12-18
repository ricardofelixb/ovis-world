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

test("major mismatch reports incompatible without opening Ovis", async () => {
  let opened = false;
  const server = startIpc(() => { opened = true; return () => {}; });
  const game = dial(server.port, server.token, 2);
  await game.closed;
  expect(game.messages).toEqual(["incompatible"]);
  expect(opened).toBe(false);
});
