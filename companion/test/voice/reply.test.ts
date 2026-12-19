import { expect, test } from "bun:test";
import { createHttpTransport, createNativeClient } from "../../src/ovis/sdk";
import { emptyWorld, reduce, type RosterRow } from "../../src/model";
import { followReply } from "../../src/voice/reply";
import { machine, row } from "../model/roster";
import { startFakeOvis } from "../fake-ovis";
import { speech } from "../fake-ovis/voice";

function project(change: Partial<RosterRow>, speechReachable = true) {
  return Object.values(reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [{ ...machine([row(change)]), speechReachable }] }).model.agents)[0];
}
const turn = (role: string, text: string, ts: string) => ({ role, ts, parts: [{ kind: "text", text }] });

async function fixture(stream: boolean, unavailable: boolean | number = false, kind = stream ? "codex" : "pi", speechReachable = true) {
  const owner = new AbortController();
  const turns = [turn("user", "Sky?", "1"), turn("assistant", "Old reply.", "2")];
  const captions: Record<string, unknown>[] = [], packets: Buffer[] = [], requests: string[] = [];
  const fake = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster: [{ pane: "p1", conversation: "orbit", status: "idle" }] }] }, {
    conversation: () => ({ source: stream ? "codex-transcript" : "pi-transcript", history_id: "orbit", turns, transcript_bytes: turns.length * 100 }),
    async speak(request) {
      const { text, voice } = await request.json() as { text: string; voice: string };
      requests.push(text);
      expect(voice).toBe(kind === "pi" ? "eve" : "george");
      if (typeof unavailable === "number") return new Response(null, { status: unavailable });
      return unavailable ? new Response(null, { status: 503 }) : speech();
    },
  });
  const transport = createHttpTransport({ url: fake.url });
  const session = createNativeClient({ transport }, "local").sessions.get("p1");
  const agent = project({ agent: kind }, speechReachable)!;
  const before = await session.read({ prompts: 2 });
  const begin = (evidence = true) => followReply(session, transport, {
    agent, input_id: "one", signal: owner.signal, speak: true,
    evidence: evidence ? { before, matches: text => text === "Sky?" } : undefined,
  }, frame => captions.push(frame), packet => packets.push(packet));
  return { before, turns, captions, packets, requests, fake, begin, async [Symbol.asyncDispose]() { owner.abort(); await fake.close(); } };
}

test("a repeated World prompt speaks only its new final answer, in bounded sentences", async () => {
  await using f = await fixture(false);
  const done = f.begin();
  await Bun.sleep(100);
  expect(f.requests).toBeEmpty();
  f.turns.push(turn("user", "Sky?", "3"), turn("assistant", "Blue. " + "a".repeat(999) + "🌟", "4"));
  await done;
  expect(f.requests).toEqual(["Blue.", "a".repeat(999), "🌟"]);
  expect(f.captions.filter(c => c.final).map(c => c.text)).toEqual(f.requests);
  expect(f.packets.map(p => [p.readUInt32LE(), p.readUInt32LE(4), p.readUInt32LE(8), p.readUInt32LE(12), p.length])).toEqual(
    f.captions.filter(c => c.final).map(c => [1, Number(c.sentence_id), 0, 2, 496]));
});

test("a watch streams complete sentences without replaying reset, thought or final text", async () => {
  await using f = await fixture(true);
  f.turns.push(turn("user", "Sky?", "3"));
  const done = f.begin();
  for (let n = 0; n < 100 && !f.fake.log.frames.some(m => m.type === "conversation-watch"); n++) await Bun.sleep(5);
  const base = { type: "conversation-delta", pane_id: "p1" } as const;
  f.fake.emit({ ...base, kind: "thinking", delta: "Private." });
  f.fake.emit({ ...base, delta: "Draft" });
  f.fake.emit({ ...base, reset: true });
  f.fake.emit({ ...base, delta: "Someone else's unbound answer." });
  await Bun.sleep(180);
  expect(f.requests).toBeEmpty();
  f.fake.emit({ ...base, codex_preview: { history_id: "orbit", transcript_bytes: 300, text: "First. Second" } });
  for (let n = 0; n < 100 && !f.requests.length; n++) await Bun.sleep(5);
  expect(f.requests).toEqual(["First."]);
  f.fake.emit({ ...base, reset: true, final: true });
  f.turns.push(turn("assistant", "First. Second", "4"));
  await done;
  expect(f.requests).toEqual(["First.", "Second"]);
});

test("a preview from before the confirmed question is never voiced even in the same history", async () => {
  await using f = await fixture(true);
  f.turns.push(turn("user", "Sky?", "3"));
  const done = f.begin();
  for (let n = 0; n < 100 && !f.fake.log.frames.some(m => m.type === "conversation-watch"); n++) await Bun.sleep(5);
  const preview = (text: string, transcript_bytes: number) => f.fake.emit({ type: "conversation-delta", pane_id: "p1",
    codex_preview: { history_id: "orbit", transcript_bytes, text } });
  preview("Not ours.", 200);
  await Bun.sleep(200);
  expect(f.requests).toBeEmpty();
  preview("Ours.", 300);
  for (let n = 0; n < 100 && !f.requests.length; n++) await Bun.sleep(5);
  expect(f.requests).toEqual(["Ours."]);
  f.turns.push(turn("assistant", "Ours.", "4"));
  await done;
});

test("speech errors retain the caption; a later user's reply is never ours", async () => {
  await using f = await fixture(false, true);
  f.turns.push(turn("user", "Sky?", "3"), turn("assistant", "Blue.", "4"));
  await f.begin();
  expect(f.captions.at(-1)).toMatchObject({ text: "Blue.", final: true, error: "Voice unavailable" });
  await using other = await fixture(false);
  other.turns.push(turn("user", "Elsewhere", "3"), turn("assistant", "Not ours.", "4"));
  await other.begin();
  expect(other.requests).toBeEmpty();
});

test("native input without a reader leaves the reply on the terminal", async () => {
  await using f = await fixture(false, false, "unknown");
  await f.begin();
  expect(f.captions).toBeEmpty();
  expect(f.requests).toBeEmpty();
});

test("missing evidence, changed history and intervening or repeated turns never authorize playback", async () => {
  for (const why of ["unconfirmed", "replaced", "intervening", "later", "duplicate", "whitespace", "split", "changed-history", "duplicate-base"]) {
    await using f = await fixture(false);
    if (why === "changed-history") f.before.history_id = "earlier";
    if (why === "duplicate-base") f.before.turns.unshift(...f.before.turns);
    if (why === "replaced") f.turns.splice(0, 2);
    if (why === "intervening") f.turns.push(turn("user", "Other", "3"));
    const question = turn("user", why === "whitespace" ? " Sky?" : "Sky?", why === "duplicate" ? "1" : "4");
    if (why === "split") question.parts.push({ kind: "text", text: "" });
    f.turns.push(question);
    if (why === "later") f.turns.push(turn("user", "Sky?", "5"));
    f.turns.push(turn("assistant", "Not ours.", "6"));
    await f.begin(why !== "unconfirmed");
    expect(f.requests).toBeEmpty();
    expect(f.captions).toBeEmpty();
  }
});

test("helpers have reply capability while work runners and unknown agents do not", () => {
  const helperCaps = project({ parent_pane_id: "parent" })?.capabilities;
  expect(helperCaps?.reply_stream).toBeTrue();
  expect(helperCaps?.reply_final).toBeTrue();
  for (const change of [{ labels: { "ovis.view": "work" } }, { agent: "unknown" }]) {
    const capabilities = project(change)?.capabilities;
    expect(capabilities?.reply_stream).toBeFalsy();
    expect(capabilities?.reply_final).toBeFalsy();
  }
});

test("hosts without speech capability never request POST /api/speech or emit captions", async () => {
  await using f = await fixture(false, false, "pi", false);
  f.turns.push(turn("user", "Sky?", "3"), turn("assistant", "Blue. Clear.", "4"));
  await f.begin();
  expect(f.requests).toBeEmpty();
  expect(f.captions).toBeEmpty();
  expect(f.packets).toBeEmpty();
});

test("unexpected 404 or 501 from /api/speech aborts silently without a Voice unavailable banner", async () => {
  for (const status of [404, 501]) {
    await using f = await fixture(false, status, "pi", true);
    f.turns.push(turn("user", "Sky?", "3"), turn("assistant", "Blue. Clear.", "4"));
    await f.begin();
    expect(f.requests).toEqual(["Blue."]);
    expect(f.captions).toBeEmpty();
    expect(f.packets).toBeEmpty();
  }
});
