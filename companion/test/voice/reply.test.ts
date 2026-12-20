import { expect, spyOn, test, vi } from "bun:test";
import * as timers from "node:timers/promises";
import { snapshot } from "../fake-ovis/scenario";
import { emptyWorld, reduce } from "../../src/model";
import { discover } from "../../src/ovis/discovery";
import { SPEECH_VOICES, speechChunks, speechText } from "../../src/ovis/extensions/speech";
import { speechChannel } from "../../src/voice/reply";
import { startFakeOvis } from "../fake-ovis";
import { speech } from "../fake-ovis/voice";

const turn = (role: string, text: string, ts: string) => ({ role, ts, parts: [{ kind: "text", text }] });
async function fixture(conversation = "", unavailable = false, fetchImpl?: typeof fetch) {
  const owner = new AbortController();
  const page = { source: "codex-transcript", history_id: "orbit", turns: [turn("user", "Sky?", "1"), turn("assistant", "Old.", "2")] as unknown[] };
  const frames: Record<string, unknown>[] = [], packets: Buffer[] = [], requests: { text: string; voice: string }[] = [];
  const fake = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster: [{ pane: "p1", conversation, status: "idle" }] }] }, {
    speech: true, conversation: () => page,
    async speak(request) {
      requests.push(await request.json() as { text: string; voice: string });
      return unavailable ? new Response(null, { status: 503 }) : speech();
    },
  });
  const config = { url: fake.url };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(initial.signal, event => { world = reduce(world, event).model; initial.abort(); }, () => {}, undefined, config);
  const channel = speechChannel({ ...config, fetchImpl }, () => world, owner.signal, f => frames.push(f), p => packets.push(p));
  const agent = () => Object.values(world.agents)[0]!;
  let grant = "sit";
  function listen(confirm_id = "one", input_id = "sit") {
    grant = input_id;
    channel.listen({ type: "speech.listen", voice: "anna", agent_key: agent().key, input_id, confirm_id }, agent(), input_id);
  }
  async function status(agent_status: "working" | "done" | "idle" | "blocked", changed_at?: number) {
    const frame = { type: "pane-status", pane_id: "p1", agent_status, changed_at } as const;
    fake.emit(frame);
    world = reduce(world, { kind: "frame", at: 1, machineId: "local", frame }).model;
    channel.sync(agent(), grant);
    await Bun.sleep(35);
  }
  return { page, frames, packets, requests, channel, listen, status, async [Symbol.asyncDispose]() { owner.abort(); await fake.close(); } };
}

test("slow visible confirmations overlap settlement and still recheck the live occupant", async () => {
  const roster = snapshot([{ pane: "p1", conversation: "", status: "working", changed_at: 1 }], 1);
  const pane = roster.panes[0]!;
  const screens: number[] = [], checks: number[] = [], spoken: string[] = [];
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const { pathname } = new URL(String(input));
    if (pathname === "/api/speech") {
      spoken.push(JSON.parse(String(init?.body)).text);
      return speech();
    }
    const start = performance.now();
    await Bun.sleep(pathname === "/api/pane/read" ? 449 : 575);
    if (pathname === "/api/session/passive") {
      checks.push(start);
      return Response.json({ snapshot: roster });
    }
    if (pathname === "/api/pane/conversation") return Response.json({ source: "scrollback", unavailable: "not_found", turns: [] });
    screens.push(start);
    const text = `› Sky?\n\n• ${pane.agent_status === "working" ? "Checking." : "Blue."}\n\n›\n\n  GPT-5 high`;
    return Response.json({ read: { ...pane, source: "visible", format: "text", truncated: false, text } });
  }, { preconnect: fetch.preconnect });
  await using f = await fixture("", false, fetchImpl);
  vi.useFakeTimers();
  // Node's promise timers don't use Bun's fake clock.
  const delay = spyOn(timers, "setTimeout").mockImplementation(async (ms = 0, value) => { await Bun.sleep(ms); return value!; });
  async function advanceUntil(ready: () => boolean) {
    for (let i = 0; i < 50 && !ready() && vi.getTimerCount(); i++) {
      vi.advanceTimersToNextTimer();
      await timers.setImmediate();
    }
  }
  try {
    f.listen();
    const working = f.status("working", 1);
    await advanceUntil(() => screens.length === 1 && checks.length >= 2 && checks.at(-1)! > screens[0]!);
    await working;
    expect(screens).toHaveLength(1);
    screens.length = checks.length = 0;
    pane.agent_status = "done";
    pane.changed_at = 2;
    const doneAt = performance.now();
    const done = f.status("done", 2);
    await advanceUntil(() => f.packets.length > 0);
    await done;
    expect(spoken).toEqual(["Blue."]);
    expect(f.packets).toHaveLength(1);
    // The first read fits inside the seated repaint window. Only the second
    // read's three round trips remain on the critical path after settlement.
    expect(performance.now() - doneAt).toBeLessThanOrEqual(2750 + 3 * 575);
    expect(screens).toHaveLength(2);
    expect(screens[1]! - doneAt).toBeGreaterThanOrEqual(2750);
    expect(checks).toHaveLength(4);
    expect(checks[0]).toBe(doneAt);
    expect(checks[3]).toBeGreaterThan(screens[1]!);
  } finally { delay.mockRestore(); vi.useRealTimers(); }
});

test.each(["", "orbit"])("only a fresh final, once, without any terminal event (binding: %s)", async conversation => {
  await using f = await fixture(conversation);
  f.listen();
  await f.status("done");
  await f.status("working");
  f.listen(); // Enabling mid-turn cannot arm a replay.
  await f.status("idle");
  expect(f.requests).toBeEmpty();
  f.page.turns.push(turn("user", "Sky?", "3"));
  await f.status("working");
  const body = "clear ".repeat(52).trim() + ".";
  f.page.turns.push(turn("assistant", `Blue.\n\n${body}`, "4"));
  await f.status("done");
  await f.status("done");
  await f.status("idle");
  expect(f.requests).toEqual([{ text: "Blue.", voice: "anna" }, { text: body, voice: "anna" }]);
  expect(f.packets.map(p => [p.readUInt32LE(), p.readUInt32LE(4), p.readUInt32LE(8), p.readUInt32LE(12), p.length])).toEqual(
    f.frames.filter(c => c.final).map(c => [1, Number(c.sentence_id), 0, 2, 496]));
});

test.each(["working", "finished", "stopped", "new grant", "blocked"])("return to a %s seated turn", async state => {
  await using f = await fixture("orbit");
  f.listen();
  await f.status("working");
  f.channel.stop("reply", true);
  if (state === "stopped") f.channel.stop("reply");
  if (state === "blocked") await f.status("blocked");
  if (state === "finished") {
    f.page.turns.push(turn("assistant", "Finished while away.", "3"));
    await f.status("done");
  }
  f.listen("back", state === "new grant" ? "other" : "sit");
  await f.status("done");
  // A resumed turn must still reject the tail captured before the pause.
  expect(f.requests).toBeEmpty();
  f.page.turns.push(turn("assistant", "Fresh.", "4"));
  await Bun.sleep(200);
  expect(f.requests.map(r => r.text)).toEqual(state === "working" ? ["Fresh."] : []);
  expect(f.frames.filter(m => m.final).map(m => m.confirm_id)).toEqual(state === "working" ? ["back"] : []);
});

test("previewing a voice in Settings keeps the paused working turn", async () => {
  await using f = await fixture("orbit");
  f.listen();
  await f.status("working");
  f.channel.stop("reply", true);
  f.channel.listen({ type: "speech.preview", confirm_id: "sample", voice: "alba" });
  for (let i = 0; i < 100 && !f.frames.at(-1)?.final; i++) await Bun.sleep(3);
  expect(f.frames.at(-1)).toMatchObject({ type: "speech.preview.audio", final: true, error: "" });
  f.listen("back");
  f.page.turns.push(turn("assistant", "Fresh.", "3"));
  await f.status("done");
  expect(f.requests.map(r => r.text)).toEqual(["Here is how I sound.", "Fresh."]);
  expect(f.frames.at(-1)).toMatchObject({ type: "voice.reply.text", confirm_id: "back", final: true });
});

test.each(["old", "commentary", "failed", "tool", "blocked", "changed", "interrupt"])("reject %s instead of searching back for prose", async why => {
  await using f = await fixture();
  f.listen();
  if (why !== "old") f.page.turns.push(turn("user", "New?", "3"));
  await f.status("working");
  if (why === "blocked") await f.status("blocked");
  if (why === "changed") f.page.history_id = "other";
  if (why === "interrupt") f.channel.interrupt();
  if (why !== "old") f.page.turns.push({ role: "assistant", parts: [{ kind: why === "tool" ? "tool" : "text",
    text: "Do not read.", failed: why === "failed",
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
])("sends Ovis fork speechText and speechChunks without a desk snippet %#", async text => {
  await using f = await fixture("orbit");
  f.listen();
  await f.status("working");
  f.page.turns = [{ role: "assistant", ts: "4", parts: [
    { kind: "text", text: "Not the answer", failed: true },
    { kind: "text", phase: "commentary", text: "Progress" },
    { kind: "text", phase: "final_answer", text },
  ] }];
  await f.status("done");
  const expected = speechChunks(speechText(text)).map(chunk => chunk.toWellFormed());
  expect(f.requests.map(r => r.text)).toEqual(expected);
  expect(f.requests.every(r => r.text.length <= 1000 && r.text.isWellFormed())).toBeTrue();
  expect(f.packets.length).toBe(expected.length);
});

test.each([["Blue.\n", ["Blue."]], ["Blue. \n\n", ["Blue."]], [" \n\t", []]])("never sends blank text for %j", async (text, sent) => {
  await using f = await fixture("orbit");
  f.listen();
  await f.status("working");
  f.page.turns = [{ role: "assistant", ts: "4", parts: [{ kind: "text", phase: "final_answer", text }] }];
  await f.status("done");
  expect(f.requests.map(r => r.text)).toEqual(sent);
  expect(f.frames.filter(c => c.final).map(c => c.more)).toEqual(sent.map(() => false));
});

test.each(["failed", "raced", "different prompt"])("a %s working read cannot veto a new final or replay it", async why => {
  await using f = await fixture();
  f.listen();
  f.page.turns.push(turn("user", "First prompt", "3"));
  if (why === "failed") f.page.history_id = "";
  const working = f.status("working");
  if (why !== "raced") await working;
  f.page.history_id = "orbit";
  f.page.turns.push(turn("user", "Revised prompt", "4"), turn("assistant", "First answer", "5"));
  await f.status("idle");
  await working;
  expect(f.requests).toEqual([{ text: "First answer", voice: "anna" }]);
  // A repeated completion with no new transcript must wait, not replay the tail.
  f.page.history_id = "";
  await f.status("working");
  f.page.history_id = "orbit";
  await f.status("done");
  expect(f.requests).toHaveLength(1);
  f.page.turns.push(turn("assistant", "First answer", "6"));
  await Bun.sleep(200);
  expect(f.requests).toHaveLength(2);
});

test("each preview is fixed, bounded to a named voice and independent of terminal focus", async () => {
  await using f = await fixture();
  for (const voice of SPEECH_VOICES) {
    f.channel.listen({ type: "speech.preview", confirm_id: voice, voice });
    for (let i = 0; i < 100 && f.frames.at(-1)?.confirm_id !== voice; i++) await Bun.sleep(3);
    expect(f.frames.at(-1)).toMatchObject({ type: "speech.preview.audio", confirm_id: voice, final: true, error: "" });
  }
  expect(f.packets.length).toBe(21);
  expect(f.requests).toEqual(SPEECH_VOICES.map(voice => ({ text: "Here is how I sound.", voice })));
  await using off = await fixture("", true);
  off.channel.listen({ type: "speech.preview", confirm_id: "failed", voice: "alba" });
  await Bun.sleep(35);
  expect(off.frames.at(-1)).toMatchObject({ final: true, error: "Voice unavailable" });
});
