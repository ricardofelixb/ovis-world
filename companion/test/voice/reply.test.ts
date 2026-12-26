import { expect, test } from "bun:test";
import { emptyWorld, reduce } from "../../src/model";
import { discover } from "../../src/ovis/discovery";
import { speechChannel, voicePreview } from "../../src/voice/reply";
import { SPEECH_VOICES, speechChunks, speechText } from "../../src/voice/speech";
import { startFakeOvis } from "../fake-ovis";
import { speech } from "../fake-ovis/voice";
import { stubEngine, withSpeech, type SpeechRequest } from "./fake-engine";

const turn = (role: string, text: string, ts: string) => ({ role, ts, parts: [{ kind: "text", text }] });
async function fixture(conversation = "", unavailable = false) {
  const owner = new AbortController();
  const page = { source: "codex-transcript", history_id: "orbit", turns: [turn("user", "Sky?", "1"), turn("assistant", "Old.", "2")] as unknown[] };
  const frames: Record<string, unknown>[] = [], packets: Buffer[] = [], requests: SpeechRequest[] = [];
  const engine = stubEngine(request => {
    requests.push(request);
    return unavailable ? new Response(null, { status: 500 }) : speech();
  });
  const fake = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster: [{ pane: "p1", conversation, status: "idle" }] }] }, {
    conversation: () => page,
  });
  const config = { url: fake.url };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
  const send = (frame: Record<string, unknown>) => void frames.push(frame), binary = (packet: Buffer) => void packets.push(packet);
  const sample = voicePreview(engine, owner.signal, send, binary);
  const channel = speechChannel(config, () => world, owner.signal, send, binary, engine, sample);
  async function status(agent_status: "working" | "done" | "idle" | "blocked") {
    const frame = { type: "pane-status", pane_id: "p1", agent_status } as const;
    fake.emit(frame);
    world = reduce(world, { kind: "frame", at: 1, machineId: "local", frame }).model;
    channel.sync();
    await Bun.sleep(35);
  }
  async function talk() {
    const agent = Object.values(world.agents)[0]!;
    const arm = await channel.talk({ voice: "anna", agent_key: agent.key, confirm_id: "talk-1" }, agent, "New?", owner.signal);
    arm?.dispatching();
    expect(arm?.finish({ agent, startedAt: performance.now() })).toBeTrue();
    await status("working");
  }
  return { page, frames, packets, requests, channel, sample, talk, status, agent: () => Object.values(world.agents)[0]!,
    drop: () => { world = emptyWorld(); channel.sync(); },
    async [Symbol.asyncDispose]() { owner.abort(); await fake.close(); } };
}

test.each(["", "orbit"])("only a fresh V final, once, without any terminal event (binding: %s)", async conversation => {
  await using f = await fixture(conversation);
  await f.talk();
  await f.status("idle");
  expect(f.requests).toBeEmpty();
  f.page.turns.push(turn("user", "New?", "3"));
  await f.status("working");
  const body = "clear ".repeat(52).trim() + ".";
  f.page.turns.push(turn("assistant", `Blue.\n\n${body}`, "4"));
  await f.status("done");
  for (let i = 0; i < 100 && f.frames.filter(c => c.final).length < 2; i++) await Bun.sleep(5);
  await f.status("done");
  await f.status("idle");
  expect(f.requests).toEqual([{ text: "Blue.", voice: "anna" }, { text: body, voice: "anna" }]);
  expect(f.packets.map(p => [p.readUInt32LE(), p.readUInt32LE(4), p.readUInt32LE(8), p.readUInt32LE(12), p.length])).toEqual(
    f.frames.filter(c => c.final).map(c => [1, Number(c.sentence_id), 0, 2, 496]));
});

test.each(["old", "commentary", "failed", "tool", "changed", "interrupt", "different prompt"])("reject %s instead of searching back for prose", async why => {
  await using f = await fixture();
  await f.talk();
  if (why === "changed") f.page.history_id = "other";
  if (why === "interrupt") f.channel.stop();
  if (why !== "old") f.page.turns.push(turn("user", why === "different prompt" ? "Other?" : "New?", "3"),
    { role: "assistant", parts: [{ kind: why === "tool" ? "tool" : "text", text: "Do not read.", failed: why === "failed",
      phase: why === "commentary" ? why : "final_answer" }] });
  await f.status("done");
  expect(f.requests).toBeEmpty();
  expect(f.frames).toBeEmpty();
});

test.each([
  "Your PIN is 1234.", "Your passcode is 4321.",
  "Your verification code is 123 456.", "Your one-time login code is 1234.",
  "Blue.\n\nBearer example", "✅", "Y", "Done", "Working: approval required…",
  "Password: synthetic\n\n```ts\n\tlet a = '<>'\n```\n[link](https://example.org/a)\n  • on/off",
  "a".repeat(999) + "🔊" + "b".repeat(9000),
])("sends speechText and speechChunks without a desk snippet %#", async text => {
  await using f = await fixture("orbit");
  await f.talk();
  f.page.turns = [turn("user", "New?", "3"), { role: "assistant", ts: "4", parts: [
    { kind: "text", text: "Not the answer", failed: true },
    { kind: "text", phase: "commentary", text: "Progress" },
    { kind: "text", phase: "final_answer", text },
  ] }];
  await f.status("done");
  const expected = speechChunks(speechText(text)).map(chunk => chunk.toWellFormed());
  if (expected.length) for (let i = 0; i < 100 && f.frames.filter(c => c.final).length < expected.length; i++) await Bun.sleep(5);
  expect(f.requests.map(r => r.text)).toEqual(expected);
  expect(f.requests.every(r => r.text.length <= 1000 && r.text.isWellFormed())).toBeTrue();
  expect(f.packets.length).toBe(expected.length);
});

test.each([["Blue.\n", ["Blue."]], ["Blue. \n\n", ["Blue."]], [" \n\t", []]])("never sends blank text for %j", async (text, sent) => {
  await using f = await fixture("orbit");
  await f.talk();
  f.page.turns = [turn("user", "New?", "3"), { role: "assistant", ts: "4", parts: [{ kind: "text", phase: "final_answer", text }] }];
  await f.status("done");
  if (sent.length) for (let i = 0; i < 100 && f.frames.filter(c => c.final).length < sent.length; i++) await Bun.sleep(5);
  expect(f.requests.map(r => r.text)).toEqual(sent);
  expect(f.frames.filter(c => c.final).map(c => c.more)).toEqual(sent.map(() => false));
});

const preview = (voice: (typeof SPEECH_VOICES)[number], confirm_id: string = voice) => ({ type: "speech.preview", confirm_id, voice }) as const;

test("each preview is fixed, bounded to a named voice and needs no live machine", async () => {
  await using f = await fixture();
  f.drop();
  for (const voice of SPEECH_VOICES) {
    f.sample.action(preview(voice));
    // World updates without a live machine must not cut the sample.
    f.channel.sync();
    for (let i = 0; i < 100 && f.frames.at(-1)?.confirm_id !== voice; i++) await Bun.sleep(3);
    expect(f.frames.at(-1)).toMatchObject({ type: "speech.preview.audio", confirm_id: voice, final: true, error: "" });
  }
  expect(f.packets.length).toBe(21);
  expect(f.requests).toEqual(SPEECH_VOICES.map(voice => ({ text: "Here is how I sound.", voice })));
  await using off = await fixture("", true);
  off.sample.action(preview("alba", "failed"));
  await Bun.sleep(35);
  expect(off.frames.at(-1)).toMatchObject({ final: true, error: "Voice unavailable" });
});

test("a preview without an engine reports it, and a stopped or replaced one sends no more", async () => {
  const frames: Record<string, unknown>[] = [], cancelled: string[] = [];
  let installed = false;
  const sample = voicePreview(stubEngine(({ voice }, signal) => new Response(new ReadableStream({ async start(controller) {
    controller.enqueue(await speech().bytes());
    signal.addEventListener("abort", () => { cancelled.push(voice); controller.error(signal.reason); });
  } })), () => installed), new AbortController().signal, frame => frames.push(frame), () => {});
  sample.action(preview("alba"));
  await Bun.sleep(20);
  expect(frames).toEqual([{ type: "speech.preview.audio", confirm_id: "alba", sentence_id: expect.any(Number), final: true, error: "Voice unavailable" }]);
  frames.length = 0;
  installed = true;
  sample.action(preview("alba"));
  await Bun.sleep(20);
  sample.action(preview("eve"));
  await Bun.sleep(20);
  sample.action({ type: "speech.stop" });
  await Bun.sleep(20);
  expect(cancelled).toEqual(["alba", "eve"]);
  expect(frames.map(f => [f.confirm_id, f.final])).toEqual([["alba", false], ["eve", false]]);
});

test("replay speaks the latest verified reply and reports when none is available", async () => {
  await using f = await fixture("orbit");
  const agent = f.agent();
  f.channel.replay({ agent_key: agent.key, confirm_id: "replay-1", voice: "anna" }, agent);
  for (let i = 0; i < 100 && !f.frames.some(c => c.final); i++) await Bun.sleep(5);
  expect(f.requests).toEqual([{ text: "Old.", voice: "anna" }]);
  expect(f.frames.at(-1)).toMatchObject({ type: "voice.reply.text", agent_key: agent.key, confirm_id: "replay-1", text: "Old.", final: true, error: "" });
  expect(f.packets).toHaveLength(1);

  f.frames.length = 0;
  f.requests.length = 0;
  f.page.turns = [turn("user", "Sky?", "1"), turn("assistant", "```ts\nconst x = 1;\n```", "2")];
  f.channel.replay({ agent_key: agent.key, confirm_id: "replay-code-only", voice: "anna" }, agent);
  for (let i = 0; i < 100 && !f.frames.length; i++) await Bun.sleep(5);
  expect(f.requests).toBeEmpty();
  expect(f.frames.at(-1)).toMatchObject({ type: "voice.reply.text", confirm_id: "replay-code-only", final: true, error: "No reply to play." });

  f.frames.length = 0;
  f.page.turns = [turn("user", "Sky?", "1"), turn("assistant", "Still here.", "2")];
  f.channel.replay({ agent_key: agent.key, confirm_id: "replay-dropped", voice: "anna" }, agent);
  f.drop();
  await Bun.sleep(40);
  expect(f.frames).toBeEmpty();
});

test("replay speaks the newest update of a working lead", async () => {
  await using f = await fixture("orbit");
  await f.status("working");
  f.page.turns.push(turn("user", "New?", "3"), { role: "assistant", ts: "4", parts: [
    { kind: "text", phase: "commentary", text: "Reading maps." }, { kind: "tool" },
    { kind: "text", phase: "commentary", text: "Halfway there." }, { kind: "tool" }] });
  const agent = f.agent();
  f.channel.replay({ agent_key: agent.key, confirm_id: "replay-1", voice: "anna" }, agent);
  for (let i = 0; i < 100 && !f.frames.some(c => c.final); i++) await Bun.sleep(5);
  expect(f.requests).toEqual([{ text: "Halfway there.", voice: "anna" }]);
});
