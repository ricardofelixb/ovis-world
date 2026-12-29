import { expect, test } from "bun:test";
import { mock } from "node:test";
import { connectHc } from "../../src/hc/client";
import { HcRoster, type Terminal } from "../../src/hc/roster";
import { hcSpeech } from "../../src/hc/speech";
import { emptyWorld, reduce } from "../../src/model";
import { fakeHc, rpc } from "../fake-hc";
import { speech as wav } from "../fake-ovis/voice";
import { stubEngine, until } from "../voice/fake-engine";

const key = "conv:remote:t1", address = "remote/t1", prompt = "How do the dials work?";

async function fixture(status: Terminal["status"] = { state: "idle" }, waitMs?: number) {
  const owner = new AbortController();
  const frames: Record<string, unknown>[] = [], spoken: string[] = [], packets: Buffer[] = [];
  let world = emptyWorld(), seq = 0, screen = `❯ ${prompt}\n● Turn them slowly.\nToken ghp_not_a_real_secret\n─────`, readGate: Promise<unknown> | undefined;
  const record: Terminal = { address, status, state: "live", created_ms: 123, cwd: "/tmp", argv: ["pi"], turn: 2 };
  const roster = new HcRoster("local", "Local", event => { world = reduce(world, event, { readOnly: true }).model; });
  roster.start({ seq, terminals: [record] }, [{ name: "remote", state: "connected" }]);
  const hc = await fakeHc({ onCall({ method, id }, peer) {
    if (method !== "terminal.read") return;
    void Promise.resolve(readGate).then(() => { peer.write(rpc(id, { text: screen, how: "screen", complete: true })); });
    return true;
  } });
  const client = await connectHc({ kind: "socket", path: hc.path }, owner.signal);
  const scope = { client, roster };
  const engine = stubEngine(({ text }) => { spoken.push(text); return wav(); });
  const speech = hcSpeech(() => scope, () => world, owner.signal, f => frames.push(f), p => packets.push(p), engine, waitMs);
  const request = { agent_key: key, confirm_id: "sample", voice: "alba" as const };
  return { frames, spoken, packets, stop: speech.stop, calls: hc.calls,
    answer: (turn = 2) => speech.answer(scope, world.agents[key]!, request, turn, prompt),
    replay: () => speech.replay(scope, world.agents[key]!, request),
    screen: (value: string) => { screen = value; }, readGate: (pending: Promise<unknown>) => { readGate = pending; },
    update(type: string, data: object) { roster.apply({ seq: ++seq, type, terminal: address, data }); speech.sync(); },
    async done() { await until(() => frames.some(f => f.final === true)); return frames.at(-1); },
    async [Symbol.asyncDispose]() { owner.abort(); await hc.close(); },
  };
}

test("speech waits for a later turn, reads no history, and redacts credentials", async () => {
  await using f = await fixture();
  f.answer();
  f.update("status", { status: { state: "working" } });
  f.update("status", { status: { state: "done" } });
  expect(f.calls.some(c => c.method === "terminal.read")).toBe(false);
  f.update("turn", { turn: 3, state: "done" });
  expect(await f.done()).toMatchObject({ type: "voice.reply.text", text: "Turn them slowly.", error: "", final: true });
  expect(f.calls.filter(c => c.method === "terminal.read").map(c => c.params)).toEqual([{ terminal: address, lines: 0 }]);
  expect(f.spoken).toEqual(["Turn them slowly."]);
  expect(f.packets.length).toBeGreaterThan(0);
});

test("Talk speaks after a three-minute turn with the default wait", async () => {
  await using f = await fixture();
  mock.timers.enable({ apis: ["setTimeout"] });
  try {
    f.answer();
    f.update("status", { status: { state: "working" } });
    mock.timers.tick(3 * 60 * 1000);
    expect(f.frames).toEqual([]);
    f.update("status", { status: { state: "done" } });
    f.update("turn", { turn: 3, state: "done" });
  } finally {
    mock.timers.reset();
  }
  expect(await f.done()).toMatchObject({ text: "Turn them slowly.", final: true });
  expect(f.spoken).toEqual(["Turn them slowly."]);
});

test("speech sees a turn that arrived before the send acknowledgement", async () => {
  await using f = await fixture();
  f.update("status", { status: { state: "done" } });
  f.update("turn", { turn: 3, state: "done" });
  f.answer(2);
  expect(await f.done()).toMatchObject({ text: "Turn them slowly.", final: true });
});

test("speech finishes silently without status, on failure, replacement or timeout", async () => {
  for (const state of ["missing", "blocked", "error", "finished", "replacement", "timeout"]) {
    await using f = await fixture(state === "missing" ? null : { state: "idle" }, 25);
    f.answer();
    if (state === "blocked" || state === "error") f.update("status", { status: { state } });
    if (state === "finished") f.update("finished", {});
    if (state === "replacement") f.update("restarted", { address, status: { state: "idle" }, state: "live", created_ms: 456, cwd: "/tmp", argv: ["pi"], turn: 3 });
    expect(await f.done()).toMatchObject({ text: "", error: "", final: true });
    expect(f.calls.map(c => c.method)).not.toContain("terminal.read");
  }
});

test("speech cancellation abandons an in-flight read without playback", async () => {
  await using f = await fixture({ state: "done" });
  const held = Promise.withResolvers<void>();
  f.readGate(held.promise);
  f.replay();
  await until(() => f.calls.some(c => c.method === "terminal.read"));
  f.stop(); held.resolve();
  await Bun.sleep(5);
  expect(f.spoken).toEqual([]);
  expect(f.frames).toEqual([]);
});

test("replay reads immediately without sending; an empty screen uses redacted status or reports nothing to play", async () => {
  await using f = await fixture({ state: "done", msg: "The dials work.\nUse ghp_not_a_real_secret" });
  f.screen(""); f.replay();
  expect(await f.done()).toMatchObject({ text: "The dials work.", error: "" });
  expect(f.calls.filter(c => c.method.startsWith("terminal.")).map(c => [c.method, c.params])).toEqual([
    ["terminal.read", { terminal: address, lines: 0 }],
  ]);
  f.frames.length = 0;
  f.update("status", { status: { state: "done", msg: "ghp_not_a_real_secret" } }); f.replay();
  expect(await f.done()).toMatchObject({ text: "", error: "No reply to play." });
});
