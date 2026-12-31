import { expect, test } from "bun:test";
import { mock } from "node:test";
import { connectHc } from "../../src/hc/client";
import { HcRoster, type Terminal } from "../../src/hc/roster";
import { hcSpeech } from "../../src/hc/speech";
import { emptyWorld, reduce } from "../../src/model";
import { fakeHc, rpc } from "../fake-hc";
import { speech as wav } from "../voice/fake-engine";
import { stubEngine, until } from "../voice/fake-engine";

const key = "conv:hc:remote:t1", address = "remote/t1", prompt = "How do the dials work?";

async function fixture(status: Terminal["status"] = { state: "idle" }, waitMs?: number, verified = false) {
  const owner = new AbortController();
  const frames: Record<string, unknown>[] = [], spoken: string[] = [], packets: Buffer[] = [];
  let world = emptyWorld(), seq = 0, screen = `❯ ${prompt}\n● Turn them slowly.\nToken ghp_not_a_real_secret\n─────`, readGate: Promise<unknown> | undefined;
  let transcript = "";
  const record: Terminal = { address, status, state: "live", created_ms: 123, cwd: "/tmp", argv: ["pi"], turn: 2,
    ...(verified && { labels: { "alma.session": "pi:id:talk-session" } }) };
  const roster = new HcRoster("local", "Local", event => { world = reduce(world, event).model; });
  roster.start({ seq, terminals: [record] }, [{ name: "remote", state: "connected" }]);
  const hc = await fakeHc({ onCall({ method, id }, peer) {
    if (method === "machine.exec") {
      void Promise.resolve(readGate).then(() => peer.write(rpc(id, { code: transcript ? 0 : 1, truncated: false, timed_out: false,
        stdout: Buffer.from(transcript).toString("base64"), stderr: "" })));
      return true;
    }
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
    transcript(answer: string, user = prompt) {
      transcript = answer ? [...(user ? [["user", user]] : []), ["assistant", answer]].map(([role, text]) =>
        JSON.stringify({ type: "message", message: { role, content: [{ type: "text", text }] } })).join("\n") : "";
    },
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

test.each(["Talk", "Replay"])("%s speaks the verified transcript without reading the screen", async mode => {
  await using f = await fixture({ state: "done" }, undefined, true);
  f.transcript("The transcript has the reply.\n```sh\necho raw code\n```\nhttps://user:password@example.invalid");
  if (mode === "Talk") { f.answer(); f.update("turn", { turn: 3, state: "done" }); }
  else f.replay();
  expect(await f.done()).toMatchObject({ text: "The transcript has the reply.", error: "" });
  expect(f.spoken).toEqual(["The transcript has the reply."]);
  expect(f.calls.find(c => c.method === "machine.exec")?.params).toMatchObject({ on: "remote" });
  expect(f.calls.map(c => c.method)).not.toContain("terminal.read");
});

test("Replay speaks the verified transcript after its prompt leaves the tail", async () => {
  await using f = await fixture({ state: "done" }, undefined, true);
  f.transcript("Only the transcript has this reply.", "");
  f.replay();
  expect(await f.done()).toMatchObject({ text: "Only the transcript has this reply." });
  expect(f.calls.map(c => c.method)).not.toContain("terminal.read");
});

test("Talk does not speak an unmatched transcript tail or an earlier screen reply", async () => {
  await using f = await fixture({ state: "done" }, undefined, true);
  f.transcript("Earlier transcript reply.", "");
  f.screen("❯ An earlier prompt\n● Earlier screen reply.\n─────");
  f.answer(); f.update("turn", { turn: 3, state: "done" });
  expect(await f.done()).toMatchObject({ text: "", final: true });
  expect(f.spoken).toEqual([]);
  expect(f.calls.map(c => c.method)).toContain("terminal.read");
});

test.each(["unavailable", "previous prompt", "missing its prompt"])("Talk uses a clean screen when the transcript is %s", async reason => {
  await using f = await fixture({ state: "done" }, undefined, true);
  if (reason === "previous prompt") f.transcript("Wrong reply.", "An earlier prompt");
  if (reason === "missing its prompt") f.transcript("Unmatched reply.", "");
  f.screen(`› ${prompt}\n• Turn them slowly.\n  \`\`\`sh\n  echo raw code\n  \`\`\`\n› Draft\n  gpt-5.5 · ~/project\n  ← for key hints`);
  f.answer(); f.update("turn", { turn: 3, state: "done" });
  expect(await f.done()).toMatchObject({ text: "Turn them slowly.", error: "" });
  expect(f.calls.filter(c => ["machine.exec", "terminal.read"].includes(c.method)).map(c => c.method))
    .toEqual(["machine.exec", "terminal.read"]);
});

test.each(["binding", "turn"])("discards a transcript when the %s changes during speech read", async change => {
  await using f = await fixture({ state: "done" }, undefined, true);
  const held = Promise.withResolvers<void>();
  f.readGate(held.promise);
  f.transcript("Wrong reply.");
  f.replay();
  try {
    await until(() => f.calls.some(c => c.method === "machine.exec"));
    if (change === "binding") f.update("restarted", { address, status: { state: "done" }, state: "live", created_ms: 456, cwd: "/tmp", argv: ["pi"], turn: 2 });
    else f.update("turn", { turn: 3, state: "done" });
  } finally { held.resolve(); }
  expect(await f.done()).toMatchObject({ text: "", final: true });
  expect(f.spoken).toEqual([]);
  expect(f.calls.map(c => c.method)).not.toContain("terminal.read");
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
