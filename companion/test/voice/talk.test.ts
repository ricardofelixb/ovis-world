import { expect, test } from "bun:test";
import { deskCard } from "../../src/ipc/card";
import { emptyWorld, reduce } from "../../src/model";
import { discover } from "../../src/ovis/discovery";
import { deskPreviews } from "../../src/ovis/preview";
import { focusedOvisTerminal as focusedTerminal } from "../fake-ovis/focused-terminal";
import { speechChunks, speechText } from "../../src/voice/speech";
import { startFakeOvis } from "../fake-ovis";
import { speech, transcription } from "../fake-ovis/voice";
import { stubEngine, withSpeech, type SpeechRequest } from "./fake-engine";

type Part = { kind: string; text: string; phase?: string; failed?: boolean };
const turn = (role: string, text: string, ts: string): { role: string; ts: string; parts: Part[] } => ({ role, ts, parts: [{ kind: "text", text }] });
const hostClock = (offset = 0) => new Date(Date.now() + 120_000 + offset).toISOString();
async function fixture(reason = "", conversation = "", beforeSubmitReceipt?: () => Promise<void>,
  harness = "codex", source = `${harness}-transcript`) {
  const page = { source, history_id: "orbit", turns: [turn("user", "Sky?", "1"), turn("assistant", "Old.", "2")] };
  const requests: SpeechRequest[] = [];
  const owner = new AbortController(), initial = new AbortController();
  const roster = [{ pane: "parent", status: "idle", conversation: "lead" },
    { pane: "helper", status: "idle", conversation, agent: harness, parent_pane_id: "parent" }] as const;
  let drive = true, screen = "";
  const fake = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster: [...roster] },
    ...reason === "draft" ? [{ at_ms: 0, send_error: "input_draft" as const }] : [],
    { at_ms: 1, prompt: { pane: "helper", question: reason.includes("approval") ? "Proceed?" : null } },
    { at_ms: 2, roster: [roster[0], { ...roster[1], conversation: "changed" }] },
  ] }, { role: () => drive ? "drive" : "watch",
    targets: pane => pane === "helper" && conversation === "bound" ? `${harness}:confirmed` : undefined,
    visible: () => screen, beforeSubmitReceipt, conversation: () => {
      if (reason === "baseline") fake.advance(2);
      if (reason === "baseline approval") fake.advance(1);
      if (reason === "baseline watch") drive = false;
      if (reason === "unreadable") return { source: "scrollback", turns: [], unavailable: "no_reader" };
      if (reason === "not_found" && !page.history_id) return { source: "scrollback", turns: [], unavailable: "not_found" };
      return reason === "not_found" || reason === "unwritten" ? { ...page, server_time: hostClock() } : page;
    } });
  const config = { url: fake.url };
  let world = emptyWorld();
  await discover(initial.signal, event => { world = reduce(world, withSpeech(event, reason !== "vanilla")).model; initial.abort(); }, () => {}, undefined, config);
  const frames: Record<string, unknown>[] = [], packets: Buffer[] = [], paths: string[] = [];
  type Gate = ReturnType<typeof Promise.withResolvers<Response>> & { signal?: AbortSignal };
  const pending = new Map<string, Gate>();
  function hold(path: string) {
    const gate: Gate = Promise.withResolvers<Response>();
    pending.set(path, gate);
    return gate;
  }
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const path = new URL(String(input)).pathname;
    paths.push(path);
    const gate = pending.get(path);
    if (!gate) {
      const response = await fetch(input, init);
      if (path !== history || !response.ok) return response;
      // Like the host, answer an unchanged transcript with 304.
      const body = await response.text(), etag = `"${Bun.hash(body)}"`;
      if (new Headers(init?.headers).get("if-none-match") !== etag) return new Response(body, { headers: { etag } });
      paths.push("unchanged");
      return new Response(null, { status: 304, headers: { etag } });
    }
    pending.delete(path);
    gate.signal = init?.signal ?? undefined;
    return gate.promise;
  }, { preconnect: fetch.preconnect });
  const engine = stubEngine((request, signal) => {
    paths.push(synthesis);
    const gate = pending.get(synthesis);
    if (gate) {
      pending.delete(synthesis);
      gate.signal = signal;
      return gate.promise;
    }
    requests.push(request);
    return speech();
  }, () => reason !== "vanilla");
  const card = deskCard({ ...config, fetchImpl }, { via: "vps", host: async (path, init) => {
    if (path.endsWith("transcribe")) {
      if (reason === "approval") fake.advance(1);
      if (reason === "changed") fake.advance(2);
      if (reason === "watch") drive = false;
      if (reason === "repaint") fake.repaint("helper");
    }
    return fetchImpl(fake.url + path, init);
  } }, focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
  e => { world = reduce(world, e).model; }, p => packets.push(p), engine);
  for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
  const agent = Object.values(world.agents).find(a => a.paneId === "helper")!;
  paths.length = 0;
  function start(voice?: "anna", clip_id = 1) {
    if (reason === "unknown") fake.dropSubmit();
    card.action({ type: "talk.begin", agent_key: agent.key, stamp: agent.previewStamp!, clip_id, ...voice && { voice } });
    card.action({ type: "voice.clip", id: clip_id, wav: new Uint8Array(6400) });
  }
  async function talk(voice?: "anna", clip_id = 1) {
    start(voice, clip_id);
    for (let i = 0; !frames.some(f => f.type === "voice.end") && i < 200; i++) await Bun.sleep(5);
    return frames.splice(frames.findIndex(f => f.type === "voice.end"), 1)[0];
  }
  async function status(agent_status: "working" | "done" | "idle", finish_id?: number) {
    const frame = { type: "pane-status", pane_id: "helper", agent_status, finish_id } as const;
    fake.emit(frame);
    world = reduce(world, { kind: "frame", at: 1, machineId: "local", frame }).model;
    card.sync();
    await Bun.sleep(60);
  }
  // The first V press here always asks this.
  function answer(...parts: Part[]) {
    const reply = { role: "assistant", ts: "4", parts };
    page.turns.push(turn("user", "Chart the southern sky", "3"), reply);
    return reply;
  }
  const said = () => frames.filter(f => f.type === "voice.reply.text" && f.final && (f.text || !f.more)).map(f => f.text);
  const closed = () => frames.some(f => f.type === "voice.reply.text" && f.final && !f.more);
  // Codex's screen with these rows above an empty composer.
  const show = (...rows: string[]) => { screen = [...rows, "", "› Ask Codex to do anything", "", "  GPT-5.4 high · 98% left", ""].join("\n"); };
  return { agent, start, talk, show, hold, paths, fake, page, requests, frames, packets, engine, card, status, answer, said, closed,
    async [Symbol.asyncDispose]() { owner.abort(); await fake.close(); } };
}

const synthesis = "engine", stt = "/api/voice/transcribe", health = "/api/health", prompt = "/api/pane/prompt", history = "/api/pane/conversation";
const permission = (role = "drive") => Response.json({ auth: { authenticated: true, role } });

test("V wakes the engine as recording starts, only for a spoken reply", async () => {
  await using f = await fixture();
  const begin = (clip_id: number, extra = {}) =>
    f.card.action({ type: "talk.begin", agent_key: f.agent.key, stamp: f.agent.previewStamp!, clip_id, ...extra });
  begin(1);
  begin(2, { stamp: "0".repeat(64), voice: "anna" });
  expect(f.engine.wakes).toBe(0);
  begin(3, { voice: "anna" });
  expect(f.engine.wakes).toBe(1);
  expect(f.requests).toBeEmpty();
});

test.each(["host", "transcript"])("voiced preflight overlaps STT even when %s finishes first", async first => {
  await using f = await fixture("", "bound");
  const transcript = f.hold(stt), host = f.hold(health), end = f.talk("anna");
  expect(f.paths).toEqual(expect.arrayContaining([stt, health, prompt, "/api/session/passive"]));
  if (first === "host") host.resolve(permission());
  else transcript.resolve(transcription());
  await Bun.sleep(0);
  expect(f.paths.filter(p => p === history || p === "/api/pane/read")).toBeEmpty();
  expect(f.fake.log.frames.some(x => x.type === "submit")).toBeFalse();
  if (first === "host") transcript.resolve(transcription());
  else host.resolve(permission());
  expect(await end).toMatchObject({ error: "" });
  expect(f.paths.filter(p => [health, prompt, history].includes(p))).toEqual([health, prompt, history, health, prompt]);
  expect(f.paths.filter(p => p === "/api/session/passive")).toHaveLength(2);
  expect(f.fake.log.frames.filter(x => x.type === "submit")).toMatchObject([{ expected_target: f.agent.target!.binding }]);
});

test.each(["watch", "unreachable"])("retry a temporary %s preflight after STT", async reason => {
  await using f = await fixture();
  const transcript = f.hold(stt), host = f.hold(health), end = f.talk("anna");
  expect(host.signal).toBeDefined();
  if (reason === "watch") host.resolve(permission("watch"));
  else host.reject(Error("offline"));
  await Bun.sleep(0);
  expect(f.paths.filter(p => p === health)).toHaveLength(1);
  transcript.resolve(transcription());
  expect(await end).toMatchObject({ error: "" });
  // On a network outage, the SDK's RestartWait probes /api/health and retries once Ovis responds.
  expect(f.paths.filter(p => p === health || p === history)).toEqual(
    reason === "unreachable" ? [health, health, health, history, health] : [health, health, history, health],
  );
  expect(f.fake.log.frames.filter(x => x.type === "submit")).toHaveLength(1);
});

test.each(["cancel", "replace", "failed STT", "cancel after STT"])("discard outstanding preflight on %s", async reason => {
  await using f = await fixture();
  const transcript = f.hold(stt), host = f.hold(health);
  f.start("anna");
  if (reason === "failed STT") transcript.resolve(transcription(""));
  if (reason === "cancel after STT") transcript.resolve(transcription());
  await Bun.sleep(0);
  if (reason === "replace") f.card.action({ type: "talk.begin", agent_key: f.agent.key, stamp: f.agent.previewStamp!, clip_id: 2 });
  else if (reason !== "failed STT") f.card.action({ type: "voice.cancel" });
  expect(host.signal?.aborted).toBeTrue();
  if (reason !== "failed STT") expect(transcript.signal?.aborted).toBeTrue();
  host.reject(Error("cancelled"));
  transcript.resolve(transcription());
  await Bun.sleep(0);
  expect(f.paths).not.toContain(history);
  expect(f.fake.log.frames.some(x => x.type === "submit")).toBeFalse();
  expect(f.frames).toEqual(reason === "failed STT" ? [{ type: "voice.end", clip_id: 1, error: "Couldn't transcribe that" }] : []);
  if (reason === "replace") expect(await f.talk("anna", 2)).toMatchObject({ clip_id: 2, error: "" });
});

test("unvoiced delivery waits for STT before its only desk check", async () => {
  await using f = await fixture();
  const transcript = f.hold(stt), end = f.talk();
  expect(f.paths).toEqual([stt]);
  transcript.resolve(transcription());
  expect(await end).toMatchObject({ error: "" });
  expect(f.paths.filter(p => [health, prompt, history].includes(p))).toEqual([health, prompt]);
});

test.each(["", "bound"])("standing voice can submit only to the named helper (%s)", async conversation => {
  await using f = await fixture("", conversation);
  expect(await f.talk()).toMatchObject({ type: "voice.end", clip_id: 1, error: "" });
  expect(f.fake.log.frames.filter(x => x.type === "submit")).toEqual([expect.objectContaining({
    agent_only: true, pane_id: "helper", text: "Chart the southern sky", ...(conversation && { expected_target: f.agent.target?.binding }),
  })]);
  expect(f.fake.log.frames.filter(x => x.type === "attach")).toMatchObject([{ keep_size: true, pane_id: "helper" }]);
  expect(f.fake.log.frames.some(x => ["input", "resize", "keys", "insert"].includes(x.type))).toBeFalse();
});

test.each([
  ["agy", "agy-transcript"], ["claude", "claude-transcript"], ["pi", "pi-transcript"],
  ["opencode", "opencode-transcript"], ["gemini", "gemini-transcript"], ["copilot", "copilot-transcript"],
  ["hermes", "hermes-transcript"], ["omp", "omp-transcript"], ["omo", "omo-transcript"], ["gjc", "gjc-transcript"],
  ["prime-agent", "pi-transcript"], ["dsh-tui", "dsh-transcript"],
])("unbound %s can submit and speak a fresh final from %s", async (harness, source) => {
  await using f = await fixture("", "", undefined, harness, source);
  expect(f.agent).toMatchObject({ agentKind: harness, target: null, capabilities: { send: false } });
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  expect(f.fake.log.frames.filter(x => x.type === "submit")).toMatchObject([
    { agent_only: true, pane_id: "helper", text: "Chart the southern sky" },
  ]);
  expect(f.fake.log.frames.find(x => x.type === "submit")).not.toHaveProperty("expected_target");
  const text = "Worked for 3s\n\n• on/off\nPassword: synthetic";
  f.page.turns.push(turn("user", "Chart the southern sky", "3"), turn("assistant", text, "4"));
  await f.status("done", 1);
  for (let i = 0; i < 100 && !f.frames.some(x => x.final && !x.more); i++) await Bun.sleep(10);
  expect(f.requests.map(r => r.text)).toEqual(speechChunks(speechText(text)));
  expect(f.fake.log.requests.some(r => r.startsWith("GET /api/pane/read"))).toBeFalse();
});

test.each(["bound", "observed"])("a non-Codex helper uses only the %s binding", async conversation => {
  await using f = await fixture("", conversation, undefined, "claude");
  const binding = conversation === "bound" ? "claude:confirmed" : undefined;
  expect(f.agent.target?.binding).toBe(binding);
  expect(await f.talk()).toMatchObject({ error: "" });
  const submits = f.fake.log.frames.filter(x => x.type === "submit");
  expect(submits).toMatchObject([{ pane_id: "helper", agent_only: true }]);
  expect(submits[0]?.expected_target).toBe(binding);
});

test.each(["not_found", "unwritten"])("uses a fresh transcript after a %s baseline, not an old copy of the prompt", async reason => {
  await using f = await fixture(reason, "", undefined, "agy");
  f.page.history_id = reason === "unwritten" ? "unwritten:helper" : "";
  f.page.turns.length = 0;
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  f.page.history_id = "prior-history";
  f.page.turns.push(turn("user", "Chart the southern sky", hostClock(-20000)), turn("assistant", "Old.", hostClock(-19000)));
  await f.status("done", 1);
  expect(f.requests).toBeEmpty();
  f.page.history_id = "new-history";
  f.page.turns.splice(0, 2, turn("user", "Chart the southern sky", hostClock()), turn("assistant", "Fresh.", hostClock()));
  await f.status("done", 2);
  for (let i = 0; i < 100 && !f.requests.length; i++) await Bun.sleep(10);
  expect(f.requests.map(r => r.text)).toEqual(["Fresh."]);
});

test.each(["vanilla", "changed", "watch", "approval", "draft", "unknown"])("refuse or report %s without retrying", async reason => {
  await using f = await fixture(reason, "", undefined, "pi");
  const end = await f.talk();
  expect(end?.error).toMatch(reason === "unknown" ? /check/i : reason === "draft" ? /draft/i : /\S/);
  expect(f.fake.log.frames.filter(x => x.type === "submit")).toHaveLength(Number(["draft", "unknown"].includes(reason)));
});

test.each(["fast", "working"])("arms before submit and speaks exactly one new %s final while standing", async pace => {
  await using f = await fixture();
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  // A fast host can finish before the world ever reports working.
  if (pace === "working") await f.status("working");
  f.page.turns.push(turn("user", "Chart the southern sky", "3"), turn("assistant", "Orion rises.\n\n- on\n- off", "4"));
  await f.status("done", 1);
  for (let i = 0; i < 100 && !f.frames.some(x => x.final && !x.more); i++) await Bun.sleep(10);
  await f.status("idle");
  await f.status("done", 2);
  await Bun.sleep(300);
  expect(f.requests.map(r => r.text)).toEqual(speechChunks(speechText("Orion rises.\n\n- on\n- off")));
  expect(f.frames.filter(x => x.type === "voice.reply.text").every(x => x.confirm_id === "talk-1" && x.agent_key === f.agent.key)).toBeTrue();
});

test.each(["accepted", "draft"])("a final seen before the %s receipt can't speak yet", async receipt => {
  const gate = Promise.withResolvers<void>();
  await using f = await fixture(receipt, "", () => gate.promise);
  const sent = f.talk("anna");
  for (let i = 0; i < 100 && !f.fake.log.frames.some(x => x.type === "submit"); i++) await Bun.sleep(5);
  expect(f.fake.log.frames.some(x => x.type === "submit")).toBeTrue();
  f.page.turns.push(turn("user", "Chart the southern sky", "3"), turn("assistant", "Orion rises.", "4"));
  await f.status("done", 1);
  await Bun.sleep(120);
  try { expect(f.requests).toBeEmpty(); } finally { gate.resolve(); }
  expect(await sent).toMatchObject({ error: receipt === "accepted" ? "" : expect.stringMatching(/draft/i) });
  if (receipt === "accepted") for (let i = 0; i < 100 && !f.requests.length; i++) await Bun.sleep(10);
  else await Bun.sleep(120);
  expect(f.requests.map(r => r.text)).toEqual(receipt === "accepted" ? ["Orion rises."] : []);
});

test("a repaint during the take doesn't lose the reply", async () => {
  await using f = await fixture("repaint");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  expect(f.fake.log.frames.filter(x => x.type === "submit")).toHaveLength(1);
  f.page.turns.push(turn("user", "Chart the southern sky", "3"), turn("assistant", "Orion rises.", "4"));
  await f.status("done", 1);
  for (let i = 0; i < 100 && !f.requests.length; i++) await Bun.sleep(10);
  expect(f.requests.map(r => r.text)).toEqual(["Orion rises."]);
});

test.each([
  ["unreadable", "agy", "agy-transcript"], ["mismatched", "dsh-tui", "pi-transcript"],
])("reports %s playback separately from successful delivery", async (reason, harness, source) => {
  await using f = await fixture(reason, "", undefined, harness, source);
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  expect(f.fake.log.frames.filter(x => x.type === "submit")).toHaveLength(1);
  expect(f.frames.filter(x => x.type === "voice.reply.text")).toEqual([expect.objectContaining({
    confirm_id: "talk-1", agent_key: f.agent.key, final: true, error: "Voice unavailable",
  })]);
  expect(f.requests).toBeEmpty();
});

test.each([["baseline", "changed"], ["baseline watch", "Drive"], ["baseline approval", "prompt"]])(
  "a desk change during the speech baseline prevents submission (%s)", async (reason, message) => {
    await using f = await fixture(reason);
    expect((await f.talk("anna"))?.error).toContain(message);
    expect(f.fake.log.frames.filter(x => x.type === "submit")).toBeEmpty();
  });

test("ignores a different prompt without losing the watch for the take", async () => {
  await using f = await fixture();
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  f.page.turns.push(turn("user", "Chart the northern sky", "3"), turn("assistant", "Ursa Major.", "4"));
  await f.status("done", 1);
  await Bun.sleep(3900); // Let the completion reads for the other turn finish.
  expect(f.requests).toBeEmpty();
  await f.status("working");
  f.page.turns.push(turn("user", "Chart the southern sky", "5"), turn("assistant", "Orion rises.", "6"));
  await f.status("done", 2);
  for (let i = 0; i < 100 && !f.requests.length; i++) await Bun.sleep(10);
  expect(f.requests.map(r => r.text)).toEqual(["Orion rises."]);
}, 8000);

test.each(["esc", "failed", "replaced", "muted"])("a standing take that is %s never speaks an old or other reply", async why => {
  await using f = await fixture(why === "failed" ? "draft" : "", "", undefined, "claude");
  expect(await f.talk(why === "muted" ? undefined : "anna")).toMatchObject({ error: why === "failed" ? expect.stringMatching(/draft/i) : "" });
  if (why === "esc") f.card.action({ type: "voice.cancel" });
  if (why === "replaced") f.card.action({ type: "talk.begin", agent_key: f.agent.key, stamp: f.agent.previewStamp!, clip_id: 2 });
  await f.status("working");
  f.page.turns.push(turn("user", "Chart the southern sky", "3"), turn("assistant", "Orion rises.", "4"));
  await f.status("done", 1);
  await Bun.sleep(300);
  expect(f.requests).toBeEmpty();
});

test("unbound Codex V reply speaks after tool calls without a top divider and skips extra settle on completed footer", async () => {
  const owner = new AbortController(), initial = new AbortController();
  let visible = "› Old prompt\n\n• Old reply.\n\n› Ask Codex to do anything\n\n  GPT-5.4 high · 98% left\n";
  const requests: SpeechRequest[] = [];
  const engine = stubEngine(request => { requests.push(request); return speech(); });
  const fake = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ pane: "p1", status: "idle", conversation: "", agent: "codex" }] },
  ] }, {
    visible: () => visible,
    conversation: () => ({ source: "scrollback", turns: [], unavailable: "not_found" }),
  });
  try {
    const config = { url: fake.url };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
    const frames: Record<string, unknown>[] = [];
    const card = deskCard(config, { via: "vps", host: (path, init) => fetch(fake.url + path, init) },
      focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
      e => { world = reduce(world, e).model; }, () => {}, engine);
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
    const agent = Object.values(world.agents)[0]!;
    card.action({ type: "talk.begin", agent_key: agent.key, stamp: agent.previewStamp!, clip_id: 1, voice: "anna" });
    card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    for (let i = 0; !frames.some(f => f.type === "voice.end") && i < 200; i++) await Bun.sleep(5);
    expect(frames.find(f => f.type === "voice.end")).toMatchObject({ error: "" });
    visible = [
      "› Chart the southern sky", "",
      "• I am checking the bell.", "",
      "• Ran sleep 10",
      "  └ (no output)", "",
      "• The bronze bell is ringing.", "",
      "  Worked for 13s • 1:26 PM", "",
      "› Ask Codex to do anything", "",
      "  GPT-5.4 high · 98% left",
      "  ← for agents · ? for shortcuts", "",
    ].join("\n");
    const doneAt = performance.now();
    const frame = { type: "pane-status", pane_id: "p1", agent_status: "done", finish_id: 1 } as const;
    fake.emit(frame);
    world = reduce(world, { kind: "frame", at: 1, machineId: "local", frame }).model;
    card.sync();
    for (let i = 0; i < 150 && !requests.length; i++) await Bun.sleep(10);
    expect(requests).toEqual([{ text: "The bronze bell is ringing.", voice: "anna" }]);
    expect(performance.now() - doneAt).toBeLessThan(1500);
  } finally { owner.abort(); await fake.close(); }
});

test("unbound Codex V reply speaks prose starting with a tool verb while still rejecting tool blocks", async () => {
  const owner = new AbortController(), initial = new AbortController();
  let visible = "› Old prompt\n\n• Old reply.\n\n› Ask Codex to do anything\n\n  GPT-5.4 high · 98% left\n";
  const requests: SpeechRequest[] = [];
  const engine = stubEngine(request => { requests.push(request); return speech(); });
  const fake = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ pane: "p1", status: "idle", conversation: "", agent: "codex" }] },
  ] }, {
    visible: () => visible,
    conversation: () => ({ source: "scrollback", turns: [], unavailable: "not_found" }),
  });
  try {
    const config = { url: fake.url };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
    const frames: Record<string, unknown>[] = [];
    const card = deskCard(config, { via: "vps", host: (path, init) => fetch(fake.url + path, init) },
      focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
      e => { world = reduce(world, e).model; }, () => {}, engine);
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
    const agent = Object.values(world.agents)[0]!;
    card.action({ type: "talk.begin", agent_key: agent.key, stamp: agent.previewStamp!, clip_id: 1, voice: "anna" });
    card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    for (let i = 0; !frames.some(f => f.type === "voice.end") && i < 200; i++) await Bun.sleep(5);
    expect(frames.find(f => f.type === "voice.end")).toMatchObject({ error: "" });
    visible = [
      "› Chart the southern sky", "",
      "• Ran bun test",
      "  └ 42 pass", "",
      "› Ask Codex to do anything", "",
      "  GPT-5.4 high · 98% left", "",
    ].join("\n");
    const toolFrame = { type: "pane-status", pane_id: "p1", agent_status: "done", finish_id: 1, finish_epoch: "e1" } as const;
    fake.emit(toolFrame);
    world = reduce(world, { kind: "frame", at: 1, machineId: "local", frame: toolFrame }).model;
    card.sync();
    await Bun.sleep(150);
    expect(requests).toBeEmpty();
    visible = [
      "› Chart the southern sky", "",
      "• Ran all 42 tests. Everything passed.", "",
      "  Worked for 5s • 1:32 PM", "",
      "› Ask Codex to do anything", "",
      "  GPT-5.4 high · 98% left", "",
    ].join("\n");
    const doneFrame = { type: "pane-status", pane_id: "p1", agent_status: "done", finish_id: 2, finish_epoch: "e1" } as const;
    fake.emit(doneFrame);
    world = reduce(world, { kind: "frame", at: 2, machineId: "local", frame: doneFrame }).model;
    card.sync();
    for (let i = 0; i < 150 && !frames.some(x => x.type === "voice.reply.text" && x.final && !x.more); i++) await Bun.sleep(10);
    expect(requests).toEqual([{ text: "Ran all 42 tests.", voice: "anna" }, { text: "Everything passed.", voice: "anna" }]);
  } finally { owner.abort(); await fake.close(); }
});

test("unbound Codex V reply speaks when prompt scrolled off screen with background notice and Ultra composer", async () => {
  const owner = new AbortController(), initial = new AbortController();
  let visible = "› Old prompt\n\n• Old reply.\n\n» Ask Codex to do anything\n\n  GPT-5.4 ultra · 98% left\n";
  const requests: SpeechRequest[] = [];
  const engine = stubEngine(request => { requests.push(request); return speech(); });
  const fake = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ pane: "p1", status: "idle", conversation: "", agent: "codex" }] },
  ] }, {
    visible: () => visible,
    conversation: () => ({ source: "scrollback", turns: [], unavailable: "not_found" }),
  });
  try {
    const config = { url: fake.url };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
    const frames: Record<string, unknown>[] = [];
    const card = deskCard(config, { via: "vps", host: (path, init) => fetch(fake.url + path, init) },
      focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
      e => { world = reduce(world, e).model; }, () => {}, engine);
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
    const agent = Object.values(world.agents)[0]!;
    card.action({ type: "talk.begin", agent_key: agent.key, stamp: agent.previewStamp!, clip_id: 1, voice: "anna" });
    card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    for (let i = 0; !frames.some(f => f.type === "voice.end") && i < 200; i++) await Bun.sleep(5);
    expect(frames.find(f => f.type === "voice.end")).toMatchObject({ error: "" });
    visible = [
      "  continued output from earlier...", "",
      "• The scrolled answer arrived.", "",
      "  Worked for 4s • 1:27 PM", "",
      "  1 background terminal running · /ps to view · /stop to close", "",
      "» Ask Codex to do anything", "",
      "  GPT-5.4 ultra · 98% left", "",
    ].join("\n");
    const frame = { type: "pane-status", pane_id: "p1", agent_status: "done", finish_id: 1 } as const;
    fake.emit(frame);
    world = reduce(world, { kind: "frame", at: 1, machineId: "local", frame }).model;
    card.sync();
    for (let i = 0; i < 150 && !requests.length; i++) await Bun.sleep(10);
    expect(requests).toEqual([{ text: "The scrolled answer arrived.", voice: "anna" }]);
  } finally { owner.abort(); await fake.close(); }
});

test("standing V survives benign metadata updates, trailing thinking parts, and Ovis markdown cleanup", async () => {
  await using f = await fixture("", "", undefined, "opencode", "opencode-transcript");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  await f.status("working");
  f.page.turns.push(
    turn("user", "Chart the southern sky", "3"),
    {
      role: "assistant", ts: "4", parts: [
        { kind: "text", text: "Check [the sky](https://example.com) now.\n\n```ts\nconst hidden = 1;\n```\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n**All clear.**" },
        { kind: "thinking", text: "internal reasoning" },
      ],
    },
  );
  await f.status("done", 1);
  // Benign status/seen flip to idle while reply is reading must not abort playback.
  await f.status("idle", 1);
  for (let i = 0; i < 100 && !f.frames.some(x => x.final && !x.more); i++) await Bun.sleep(10);
  expect(f.requests.map(r => r.text)).toEqual(["Check the sky now.", "All clear."]);
});

test.each(["speech.stop", "voice.cancel"] as const)("%s only cancels its own playback channel", async type => {
  await using f = await fixture();
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  await f.status("working");
  f.card.action({ type });
  f.page.turns.push(turn("user", "Chart the southern sky", "3"), turn("assistant", "Clear.", "4"));
  await f.status("done", 1);
  if (type === "speech.stop") for (let i = 0; i < 100 && !f.requests.length; i++) await Bun.sleep(10);
  expect(f.requests.map(r => r.text)).toEqual(type === "speech.stop" ? ["Clear."] : []);
});

test("unbound Codex at revision 0 speaks its first V reply", async () => {
  const owner = new AbortController(), initial = new AbortController();
  let visible = "› Ask Codex to do anything\n\n  GPT-5.4 high · 100% left\n";
  const requests: SpeechRequest[] = [];
  const engine = stubEngine(request => { requests.push(request); return speech(); });
  const fake = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ pane: "p1", status: "idle", conversation: "", agent: "codex", revision: 0 }] },
  ] }, {
    visible: () => visible,
    conversation: () => ({ source: "scrollback", turns: [], unavailable: "not_found" }),
  });
  try {
    const config = { url: fake.url };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
    const frames: Record<string, unknown>[] = [];
    const card = deskCard(config, { via: "vps", host: (path, init) => fetch(fake.url + path, init) },
      focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
      e => { world = reduce(world, e).model; }, () => {}, engine);
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
    const agent = Object.values(world.agents)[0]!;
    card.action({ type: "talk.begin", agent_key: agent.key, stamp: agent.previewStamp!, clip_id: 1, voice: "anna" });
    card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    for (let i = 0; !frames.some(f => f.type === "voice.end") && i < 200; i++) await Bun.sleep(5);
    expect(frames.find(f => f.type === "voice.end")).toMatchObject({ error: "" });
    visible = "› Chart the southern sky\n\n• Ready on revision zero.\n\n  Worked for 2s • 1:30 PM\n\n› Ask Codex to do anything\n\n  GPT-5.4 high · 99% left\n";
    const frame = { type: "pane-status", pane_id: "p1", agent_status: "done", finish_id: 1 } as const;
    fake.emit(frame);
    world = reduce(world, { kind: "frame", at: 1, machineId: "local", frame }).model;
    card.sync();
    for (let i = 0; i < 150 && !requests.length; i++) await Bun.sleep(10);
    expect(requests).toEqual([{ text: "Ready on revision zero.", voice: "anna" }]);
  } finally { owner.abort(); await fake.close(); }
});

test("unbound Codex visible fallback refreshes before after an STT repaint", async () => {
  const owner = new AbortController(), initial = new AbortController();
  let visible = "› Ask Codex to do anything\n\n  GPT-5.4 high · 100% left\n";
  const requests: SpeechRequest[] = [];
  const engine = stubEngine(request => { requests.push(request); return speech(); });
  const fake = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ pane: "p1", status: "idle", conversation: "", agent: "codex", revision: 0 }] },
  ] }, {
    visible: () => visible,
    conversation: () => ({ source: "scrollback", turns: [], unavailable: "not_found" }),
  });
  try {
    const config = { url: fake.url };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
    const frames: Record<string, unknown>[] = [];
    const card = deskCard(config, { via: "vps", host: (path, init) => {
      if (path.endsWith("transcribe")) fake.repaint("p1");
      return fetch(fake.url + path, init);
    } }, focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
      e => { world = reduce(world, e).model; }, () => {}, engine);
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
    const agent = Object.values(world.agents)[0]!;
    card.action({ type: "talk.begin", agent_key: agent.key, stamp: agent.previewStamp!, clip_id: 1, voice: "anna" });
    card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    for (let i = 0; !frames.some(f => f.type === "voice.end") && i < 200; i++) await Bun.sleep(5);
    expect(frames.find(f => f.type === "voice.end")).toMatchObject({ error: "" });
    visible = "› Chart the southern sky\n\n• Repainted during STT.\n\n  Worked for 2s • 1:30 PM\n\n› Ask Codex to do anything\n\n  GPT-5.4 high · 99% left\n";
    const frame = { type: "pane-status", pane_id: "p1", agent_status: "done", finish_id: 1 } as const;
    fake.emit(frame);
    world = reduce(world, { kind: "frame", at: 1, machineId: "local", frame }).model;
    card.sync();
    for (let i = 0; i < 150 && !requests.length; i++) await Bun.sleep(10);
    expect(requests).toEqual([{ text: "Repainted during STT.", voice: "anna" }]);
  } finally { owner.abort(); await fake.close(); }
});

test("status drift during baseline read still delivers unvoiced via the shared after check", async () => {
  const owner = new AbortController(), initial = new AbortController();
  const page = { source: "agy-transcript", history_id: "orbit", turns: [turn("user", "Sky?", "1"), turn("assistant", "Old.", "2")] };
  const engine = stubEngine();
  const fake = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ pane: "p1", status: "idle", conversation: "", agent: "agy" }] },
    { at_ms: 1, roster: [{ pane: "p1", status: "working", conversation: "", agent: "agy" }] },
  ] }, {
    conversation: () => {
      fake.advance(1);
      return page;
    },
  });
  try {
    const config = { url: fake.url };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
    const frames: Record<string, unknown>[] = [], packets: Buffer[] = [], paths: string[] = [];
    const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
      paths.push(new URL(String(input)).pathname);
      return fetch(input, init);
    }, { preconnect: fetch.preconnect });
    const card = deskCard({ ...config, fetchImpl }, { via: "vps", host: (path, init) => fetchImpl(fake.url + path, init) },
      focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
      e => { world = reduce(world, e).model; }, () => {}, engine);
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
    const agent = Object.values(world.agents)[0]!;
    paths.length = 0;
    card.action({ type: "talk.begin", agent_key: agent.key, stamp: agent.previewStamp!, clip_id: 1, voice: "anna" });
    card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    for (let i = 0; !frames.some(f => f.type === "voice.end") && i < 200; i++) await Bun.sleep(5);
    expect(frames.find(f => f.type === "voice.end")).toMatchObject({ error: "" });
    expect(frames.filter(f => f.type === "voice.reply.text")).toEqual([expect.objectContaining({
      confirm_id: "talk-1", agent_key: agent.key, final: true, error: "Voice unavailable",
    })]);
    expect(fake.log.frames.filter(x => x.type === "submit")).toHaveLength(1);
    expect(paths.filter(p => p === "/api/session/passive")).toHaveLength(2);
  } finally { owner.abort(); await fake.close(); }
});

test("unbound agent acquiring its first session after V submit still speaks its reply", async () => {
  const owner = new AbortController(), initial = new AbortController();
  const turns: unknown[] = [];
  let historyId = "";
  const requests: SpeechRequest[] = [];
  const engine = stubEngine(request => { requests.push(request); return speech(); });
  const fake = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ pane: "p1", status: "idle", conversation: "", confirmed: false, agent: "agy" }] },
    { at_ms: 1, roster: [{ pane: "p1", status: "done", conversation: "first-session", confirmed: false, agent: "agy", finish_id: 1 }] },
  ] }, {
    conversation: () => historyId
      ? { source: "agy-transcript", history_id: historyId, server_time: hostClock(), turns }
      : { source: "scrollback", turns: [], unavailable: "not_found" },
  });
  try {
    const config = { url: fake.url };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
    const frames: Record<string, unknown>[] = [];
    const card = deskCard(config, { via: "vps", host: (path, init) => fetch(fake.url + path, init) },
      focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
      e => { world = reduce(world, e).model; }, () => {}, engine);
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
    const agent = Object.values(world.agents)[0]!;
    card.action({ type: "talk.begin", agent_key: agent.key, stamp: agent.previewStamp!, clip_id: 1, voice: "anna" });
    card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    for (let i = 0; !frames.some(f => f.type === "voice.end") && i < 200; i++) await Bun.sleep(5);
    expect(frames.find(f => f.type === "voice.end")).toMatchObject({ error: "" });
    historyId = "first-session";
    turns.push(turn("user", "Chart the southern sky", hostClock()), turn("assistant", "Session acquired.", hostClock()));
    fake.advance(1);
    const refresh = new AbortController();
    await discover(refresh.signal, event => {
      if (event.kind === "roster") event.machine.voiceConfigured = card.enabled;
      if (event.kind === "snapshot") for (const machine of event.machines) machine.voiceConfigured = card.enabled;
      world = reduce(world, withSpeech(event)).model;
      refresh.abort();
    }, () => {}, undefined, config);
    card.sync();
    // A second sync after promotion must keep tracking the promoted live key.
    card.sync();
    for (let i = 0; i < 150 && !requests.length; i++) await Bun.sleep(10);
    expect(requests).toEqual([{ text: "Session acquired.", voice: "anna" }]);
  } finally { owner.abort(); await fake.close(); }
});

test("unbound agent acquiring its first session before the send receipt arrives still speaks after receipt", async () => {
  const owner = new AbortController(), initial = new AbortController();
  const turns: unknown[] = [];
  let historyId = "";
  const requests: SpeechRequest[] = [];
  const engine = stubEngine(request => { requests.push(request); return speech(); });
  let releaseReceipt!: () => void;
  let reachedSend!: () => void;
  const atSend = new Promise<void>(resolve => { reachedSend = resolve; });
  const holdReceipt = new Promise<void>(resolve => { releaseReceipt = resolve; });
  const fake = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ pane: "p1", status: "idle", conversation: "", confirmed: false, agent: "agy" }] },
    { at_ms: 1, roster: [{ pane: "p1", status: "done", conversation: "first-session", confirmed: false, agent: "agy", finish_id: 1 }] },
  ] }, {
    beforeSubmitReceipt: async () => {
      reachedSend();
      await holdReceipt;
    },
    conversation: () => historyId
      ? { source: "agy-transcript", history_id: historyId, server_time: hostClock(), turns }
      : { source: "scrollback", turns: [], unavailable: "not_found" },
  });
  try {
    const config = { url: fake.url };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
    const frames: Record<string, unknown>[] = [];
    const card = deskCard(config, { via: "vps", host: (path, init) => fetch(fake.url + path, init) },
      focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
      e => { world = reduce(world, e).model; }, () => {}, engine);
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
    const agent = Object.values(world.agents)[0]!;
    card.action({ type: "talk.begin", agent_key: agent.key, stamp: agent.previewStamp!, clip_id: 1, voice: "anna" });
    card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    await atSend;
    // Promote on the same pane while the send receipt is still in flight.
    historyId = "first-session";
    turns.push(turn("user", "Chart the southern sky", hostClock()), turn("assistant", "Session acquired before receipt.", hostClock()));
    fake.advance(1);
    const refresh = new AbortController();
    await discover(refresh.signal, event => {
      if (event.kind === "roster") event.machine.voiceConfigured = card.enabled;
      if (event.kind === "snapshot") for (const machine of event.machines) machine.voiceConfigured = card.enabled;
      world = reduce(world, withSpeech(event)).model;
      refresh.abort();
    }, () => {}, undefined, config);
    card.sync();
    card.sync();
    await Bun.sleep(80);
    // Must neither fail the take nor speak before the host confirms delivery.
    expect(frames.filter(f => f.type === "voice.end")).toBeEmpty();
    expect(requests).toBeEmpty();
    releaseReceipt();
    for (let i = 0; !frames.some(f => f.type === "voice.end") && i < 200; i++) await Bun.sleep(5);
    expect(frames.find(f => f.type === "voice.end")).toMatchObject({ error: "" });
    for (let i = 0; i < 150 && !requests.length; i++) await Bun.sleep(10);
    expect(requests).toEqual([{ text: "Session acquired before receipt.", voice: "anna" }]);
  } finally { releaseReceipt?.(); owner.abort(); await fake.close(); }
});

test("unbound agent with readable transcript and an away prior session still speaks after pre-receipt confirmation", async () => {
  const owner = new AbortController(), initial = new AbortController();
  const turns: unknown[] = [
    turn("user", "Earlier prompt", hostClock(-5000)),
    turn("assistant", "Earlier answer.", hostClock(-4000)),
  ];
  const requests: SpeechRequest[] = [];
  const engine = stubEngine(request => { requests.push(request); return speech(); });
  let releaseReceipt!: () => void;
  let reachedSend!: () => void;
  const atSend = new Promise<void>(resolve => { reachedSend = resolve; });
  const holdReceipt = new Promise<void>(resolve => { releaseReceipt = resolve; });
  let target: string | undefined = "agy:old-session";
  const fake = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ pane: "p1", status: "idle", conversation: "old-session", confirmed: false, agent: "agy" }] },
    { at_ms: 1, roster: [{ pane: "p1", status: "idle", conversation: "", confirmed: false, agent: "agy" }] },
    { at_ms: 2, roster: [{ pane: "p1", status: "done", conversation: "current-session", confirmed: false, agent: "agy", finish_id: 1 }] },
  ] }, {
    targets: pane => pane === "p1" ? target : undefined,
    beforeSubmitReceipt: async () => {
      reachedSend();
      await holdReceipt;
    },
    conversation: () => ({ source: "agy-transcript", history_id: "current-session", server_time: hostClock(), turns }),
  });
  try {
    const config = { url: fake.url };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
    const frames: Record<string, unknown>[] = [];
    const card = deskCard(config, { via: "vps", host: (path, init) => fetch(fake.url + path, init) },
      focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
      e => { world = reduce(world, e).model; }, () => {}, engine);
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
    const syncRoster = async (at: number) => {
      fake.advance(at);
      const refresh = new AbortController();
      await discover(refresh.signal, event => {
        if (event.kind === "snapshot") {
          withSpeech(event);
          const machine = event.machines[0]!;
          machine.voiceConfigured = card.enabled;
          world = reduce(world, { kind: "roster", at: event.at, machine }).model;
        }
        refresh.abort();
      }, () => {}, undefined, config);
    };
    // Step 1 leaves conv:local:old-session marked away while p1 becomes unbound term:local:p1.
    target = undefined;
    await syncRoster(1);
    expect(world.agents["conv:local:old-session"]?.freshness).toBe("away");
    const unbound = world.agents["term:local:p1"]!;
    expect(unbound?.freshness).toBe("live");
    card.action({ type: "talk.begin", agent_key: unbound.key, stamp: unbound.previewStamp!, clip_id: 1, voice: "anna" });
    card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    await atSend;
    // Step 2 confirms current-session (same history_id as baseline) while the away row is still present.
    target = "agy:current-session";
    turns.push(turn("user", "Chart the southern sky", hostClock()), turn("assistant", "Confirmed same transcript.", hostClock()));
    await syncRoster(2);
    expect(world.agents["conv:local:old-session"]?.freshness).toBe("away");
    expect(world.agents["conv:local:current-session"]?.freshness).toBe("live");
    card.sync();
    card.sync();
    await Bun.sleep(80);
    expect(frames.filter(f => f.type === "voice.end")).toBeEmpty();
    expect(requests).toBeEmpty();
    releaseReceipt();
    for (let i = 0; !frames.some(f => f.type === "voice.end") && i < 200; i++) await Bun.sleep(5);
    expect(frames.find(f => f.type === "voice.end")).toMatchObject({ error: "" });
    for (let i = 0; i < 150 && !requests.length; i++) await Bun.sleep(10);
    expect(requests).toEqual([{ text: "Confirmed same transcript.", voice: "anna" }]);
  } finally { releaseReceipt?.(); owner.abort(); await fake.close(); }
});

test("speech.replay speaks the latest verified reply even without drive permission or when blocked", async () => {
  await using f = await fixture("watch", "bound");
  f.card.action({ type: "speech.replay", agent_key: f.agent.key, stamp: f.agent.previewStamp!, confirm_id: "replay-1", voice: "eve" });
  for (let i = 0; i < 100 && !f.frames.some(x => x.type === "voice.reply.text" && x.final); i++) await Bun.sleep(5);
  expect(f.requests).toEqual([{ text: "Old.", voice: "eve" }]);
  expect(f.frames.at(-1)).toMatchObject({ type: "voice.reply.text", agent_key: f.agent.key, confirm_id: "replay-1", text: "Old.", final: true, error: "" });
  expect(f.fake.log.frames.some(x => x.type === "submit")).toBeFalse();
});

test("speech.replay rejects stale stamps, focused desks, and empty replies, and stops on voice.cancel", async () => {
  await using f = await fixture("", "bound");
  f.card.action({ type: "speech.replay", agent_key: f.agent.key, stamp: "0".repeat(64), confirm_id: "replay-stale", voice: "anna" });
  expect(f.frames.at(-1)).toMatchObject({ type: "voice.reply.text", confirm_id: "replay-stale", final: true, error: "Voice unavailable" });
  f.frames.length = 0;
  f.page.turns = [turn("user", "Sky?", "1")];
  f.card.action({ type: "speech.replay", agent_key: f.agent.key, stamp: f.agent.previewStamp!, confirm_id: "replay-empty", voice: "anna" });
  for (let i = 0; i < 100 && !f.frames.length; i++) await Bun.sleep(5);
  expect(f.frames.at(-1)).toMatchObject({ type: "voice.reply.text", confirm_id: "replay-empty", final: true, error: "No reply to play." });
  f.frames.length = 0;
  f.page.turns = [turn("user", "Sky?", "1"), turn("assistant", "Latest answer.", "2")];
  f.card.focus(f.agent.key);
  f.card.action({ type: "speech.replay", agent_key: f.agent.key, stamp: f.agent.previewStamp!, confirm_id: "replay-focused", voice: "anna" });
  await Bun.sleep(30);
  expect(f.frames).toBeEmpty();
  f.card.focus(null);
  const speakGate = f.hold(synthesis);
  f.card.action({ type: "speech.replay", agent_key: f.agent.key, stamp: f.agent.previewStamp!, confirm_id: "replay-cancel", voice: "anna" });
  for (let i = 0; i < 100 && !speakGate.signal; i++) await Bun.sleep(5);
  expect(speakGate.signal?.aborted).toBeFalse();
  f.card.action({ type: "voice.cancel" });
  expect(speakGate.signal?.aborted).toBeTrue();
  speakGate.reject(Error("cancelled"));
  await Bun.sleep(20);
  expect(f.frames).toBeEmpty();
});

const text = (value: string, phase?: string): Part => ({ kind: "text", text: value, ...phase && { phase } });
const tool: Part = { kind: "tool", text: "" };
async function until(check: () => boolean, ms = 6000) {
  for (const end = performance.now() + ms; !check() && performance.now() < end;) await Bun.sleep(10);
  expect(check()).toBeTrue();
}

test.each(["idle", "working"] as const)("V to an %s agent speaks its answer mid-task, then only the final message", async before => {
  await using f = await fixture("", "", undefined, "claude");
  if (before === "working") await f.status("working");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  await f.status("working");
  const reply = f.answer(text("Halfway there."), tool);
  await until(() => f.said().length === 1);
  // The empty frame marks the end of the early answer, not of the take.
  expect(f.frames.filter(x => x.type === "voice.reply.text" && x.final)).toMatchObject([
    { text: "Halfway there.", more: true, error: "" }, { text: "", more: true, error: "" }]);
  // Later progress and world updates neither speak again nor keep the transcript reads going.
  reply.parts.push(text("Now the tests."), tool);
  const reads = f.paths.filter(p => p === history).length;
  for (let i = 0; i < 5; i++) await f.status("working");
  await Bun.sleep(1500);
  expect(f.paths.filter(p => p === history)).toHaveLength(reads);
  expect(f.said()).toEqual(["Halfway there."]);
  reply.parts.push(text("Chart finished.", "final_answer"));
  await f.status("done", 1);
  await until(f.closed);
  await f.status("idle");
  expect(f.requests.map(r => r.text)).toEqual(["Halfway there.", "Chart finished."]);
}, 10000);

test("world updates while the early answer is synthesized neither cut nor repeat it, and the final follows", async () => {
  await using f = await fixture("", "", undefined, "claude");
  await f.status("working");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  const gate = f.hold(synthesis);
  const reply = f.answer(text("Halfway there."), tool);
  await until(() => !!gate.signal);
  for (let i = 0; i < 3; i++) await f.status("working");
  reply.parts.push(text("Chart finished.", "final_answer"));
  await f.status("done", 1);
  await Bun.sleep(200);
  expect(gate.signal?.aborted).toBeFalse();
  expect(f.requests).toBeEmpty();
  gate.resolve(speech());
  await until(f.closed);
  expect(f.said()).toEqual(["Halfway there.", "Chart finished."]);
}, 10000);

test.each([
  ["Orion rises.", []], ["Orion rises.\n\nVega sets.", ["Vega sets."]], ["Orion rises. Vega sets.", ["Vega sets."]],
  ["Orion rises, and Vega sets.", ["and Vega sets."]], ["Orion rises—Vega sets.", ["Vega sets."]], ["Orion rises. ✅", []],
  ["Orion rises ✅ and Vega sets.", ["✅ and Vega sets."]],
  ["Orion rises.5 degrees.", ["Orion rises.5 degrees."]], ["Orion rises% more.", ["Orion rises% more."]],
])("a final of %j never repeats the early answer, and the take closes", async (final, rest) => {
  await using f = await fixture("", "", undefined, "claude");
  await f.status("working");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  const reply = f.answer(text("Orion rises."), tool);
  await until(() => f.said().length === 1);
  reply.parts.push(text(final, "final_answer"));
  await f.status("done", 1);
  await until(f.closed, 9000);
  expect(f.requests.map(r => r.text)).toEqual(["Orion rises.", ...rest]);
  if (!rest.length) expect(f.frames.at(-1)).toMatchObject({ confirm_id: "talk-1", text: "", final: true, error: "" });
}, 12000);

test("a symbol in the early answer doesn't make the final repeat it", async () => {
  await using f = await fixture("", "", undefined, "claude");
  await f.status("working");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  const reply = f.answer(text("Orion rises ✅"), tool);
  await until(() => f.said().length === 1);
  reply.parts.push(text("Orion rises, and Vega sets.", "final_answer"));
  await f.status("done", 1);
  await until(f.closed, 9000);
  expect(f.requests.at(-1)?.text).toBe("and Vega sets.");
}, 12000);

test("the take closes when work ends without a final message", async () => {
  await using f = await fixture("", "", undefined, "claude");
  await f.status("working");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  f.answer(text("Halfway there."), tool);
  await until(() => f.said().length === 1);
  await f.status("done", 1);
  await until(f.closed, 9000);
  expect(f.said()).toEqual(["Halfway there.", ""]);
}, 12000);

test.each([
  ["a code-only final", [text("```ts\nlet a = 1;\n```", "final_answer")]],
  ["code-only replies", [text("```ts\nlet a = 1;\n```"), tool, text("```ts\nlet b = 2;\n```", "final_answer")]],
  ["no final text", [tool]],
])("the take closes after %s with no early answer", async (_, parts) => {
  await using f = await fixture("", "", undefined, "claude");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  await f.status("working");
  f.answer(...parts);
  await f.status("done", 1);
  await until(f.closed, 9000);
  expect(f.requests).toBeEmpty();
  expect(f.frames.at(-1)).toMatchObject({ confirm_id: "talk-1", text: "", final: true, error: "" });
}, 12000);

const asked = "› Chart the southern sky", ran = ["", "• Ran sleep 10", "  └ (no output)"], footer = (time: string) => ["", `  Worked for ${time}`];
test.each([
  ["another prompt was answered before", ["› Sky?", "", "• Old.", ...footer("2s • 1:20 PM")]],
  ["the same prompt was answered before", [asked, ...ran, ...footer("9s • 1:20 PM")]],
])("a Codex screen with only tool output closes the take when %s", async (_, before) => {
  await using f = await fixture("unreadable");
  f.show(...before);
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  await f.status("working");
  f.show(...before, "", asked, ...ran, ...footer("13s • 1:26 PM"));
  await f.status("done", 1);
  await until(f.closed, 9000);
  expect(f.requests).toBeEmpty();
  expect(f.frames.at(-1)).toMatchObject({ confirm_id: "talk-1", text: "", final: true, error: "" });
}, 12000);

test.each([
  ["another prompt's work ended", ["› Sky?"], ["› Sky?", ...ran, ...footer("13s • 1:26 PM")]],
  ["an older copy of the prompt is all it shows", [asked, ...ran, ...footer("9s • 1:20 PM")], [asked, ...ran, ...footer("9s • 1:20 PM")]],
  ["an older copy of the prompt was still being worked on", [asked, ...ran], [asked, ...ran, ...footer("13s • 1:26 PM")]],
  ["the work has no completion footer", ["› Sky?"], ["› Sky?", "", asked, ...ran]],
])("a Codex screen keeps the take open when %s", async (_, before, after) => {
  await using f = await fixture("unreadable");
  f.show(...before);
  await f.status("working");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  f.show(...after);
  await f.status("done", 1);
  await Bun.sleep(5000);
  expect(f.closed()).toBeFalse();
  await f.status("working");
  f.show(...after, "", asked, "", "• All charted.", ...footer("4s • 1:30 PM"));
  await f.status("done", 2);
  await until(f.closed, 9000);
  expect(f.said()).toEqual(["All charted."]);
}, 18000);

test("a recorded message keeps the take open until the agent has worked on it", async () => {
  await using f = await fixture("", "", undefined, "claude");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  const reply = f.answer(tool);
  await f.status("done");
  await Bun.sleep(6000);
  expect(f.closed()).toBeFalse();
  await f.status("working");
  reply.parts.push(text("All done.", "final_answer"));
  await f.status("done", 1);
  await until(f.closed, 9000);
  expect(f.said()).toEqual(["All done."]);
}, 18000);

test("waits for a message the agent takes in only after a long tool call, and never matches an older copy", async () => {
  await using f = await fixture("", "", undefined, "claude");
  f.page.turns = [turn("user", "Chart the southern sky", "1"), { role: "assistant", ts: "2", parts: [text("Old answer."), tool] }];
  await f.status("working");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  await Bun.sleep(2800);
  expect(f.requests).toBeEmpty();
  expect(f.paths).toContain("unchanged");
  f.answer(text("Fresh answer."), tool, text("More progress."), tool);
  await until(() => f.said().length === 1);
  expect(f.said()).toEqual(["Fresh answer."]);
}, 10000);

test.each([["codex", ["Halfway there."]], ["claude", ["Visible words."]]])("%s commentary", async (harness, spoken) => {
  await using f = await fixture("", "", undefined, harness);
  await f.status("working");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  f.answer({ kind: "thinking", text: "Private." }, { ...text("Error: overloaded"), failed: true }, { kind: "skill", text: "" },
    text("Halfway there.", "commentary"), tool, text("Visible words."), tool);
  await until(() => f.said().length === 1);
  expect(f.said()).toEqual(spoken);
});

test("a reader that streams text is spoken only once the part is complete", async () => {
  await using f = await fixture("", "", undefined, "opencode");
  await f.status("working");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  const reply = f.answer(text("Halfw"));
  await Bun.sleep(2800);
  expect(f.requests).toBeEmpty();
  reply.parts = [text("Halfway there."), tool];
  await until(() => f.said().length === 1);
  expect(f.said()).toEqual(["Halfway there."]);
}, 10000);

test("a failed early synthesis still lets the whole final message play", async () => {
  await using f = await fixture("", "", undefined, "claude");
  await f.status("working");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  const gate = f.hold(synthesis);
  const reply = f.answer(text("Orion rises."), tool);
  await until(() => !!gate.signal);
  gate.resolve(new Response(null, { status: 503 }));
  await Bun.sleep(50);
  expect(f.frames.filter(x => x.type === "voice.reply.text" && x.text)).toBeEmpty();
  reply.parts.push(text("Orion rises. Vega sets.", "final_answer"));
  await f.status("done", 1);
  await until(f.closed);
  expect(f.said()).toEqual(["Orion rises.", "Vega sets."]);
  expect(f.frames.every(x => !x.error)).toBeTrue();
});

test.each(["esc", "replaced"])("%s stops an early answer and its transcript reads", async why => {
  await using f = await fixture("", "", undefined, "claude");
  await f.status("working");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  const gate = f.hold(synthesis);
  f.answer(text("Halfway there."), tool);
  await until(() => !!gate.signal);
  if (why === "esc") f.card.action({ type: "voice.cancel" });
  else f.card.action({ type: "talk.begin", agent_key: f.agent.key, stamp: f.agent.previewStamp!, clip_id: 2 });
  expect(gate.signal?.aborted).toBeTrue();
  gate.reject(Error("cancelled"));
  const reads = f.paths.filter(p => p === history).length;
  await Bun.sleep(1200);
  await f.status("done", 1);
  expect(f.paths.filter(p => p === history)).toHaveLength(reads);
  expect(f.said()).toBeEmpty();
});

test("an early answer recorded before the send receipt waits for it", async () => {
  const gate = Promise.withResolvers<void>();
  await using f = await fixture("", "", () => gate.promise, "claude");
  await f.status("working");
  f.start("anna");
  await until(() => f.fake.log.frames.some(x => x.type === "submit"));
  f.answer(text("Halfway there."), tool);
  await f.status("working");
  await Bun.sleep(1300);
  try { expect(f.requests).toBeEmpty(); } finally { gate.resolve(); }
  await until(() => f.said().length === 1);
  expect(f.frames.findIndex(x => x.type === "voice.end" && x.error === "")).toBe(0);
  expect(f.said()).toEqual(["Halfway there."]);
}, 10000);

const replay = (f: Awaited<ReturnType<typeof fixture>>) => f.card.action({ type: "speech.replay", agent_key: f.agent.key,
  stamp: f.agent.previewStamp!, confirm_id: "replay-1", voice: "anna" });
const none = "No reply to play.";
const code = text("```ts\nconst x = 1;\n```");
test.each<[string, "working" | "done", string, Part[], string]>([
  ["text before a tool call", "working", "claude", [text("Halfway there."), tool], "Halfway there."],
  ["only the newest update", "working", "claude", [text("Reading maps."), tool, text("Halfway there."), tool, tool], "Halfway there."],
  ["Codex commentary", "working", "codex", [text("Halfway there.", "commentary"), tool], "Halfway there."],
  ["no Claude thinking", "working", "claude", [text("Halfway there."), tool, text("Private.", "commentary"), tool], "Halfway there."],
  ["no thinking, skill or failed part", "working", "codex", [text("Halfway there."), { kind: "thinking", text: "Private." },
    { kind: "skill", text: "Private." }, { ...text("Error: overloaded"), failed: true }], "Halfway there."],
  ["no half-written text", "working", "opencode", [text("Halfway there."), tool, text("Now the te")], "Halfway there."],
  ["the turn before when nothing is written yet", "working", "opencode", [], "Old."],
  ["the final reply", "done", "codex", [text("Halfway there.", "commentary"), tool, text("Chart"), text("finished.")], "Chart finished."],
  ["no update in place of an unspeakable final", "done", "claude", [text("Halfway there."), tool, code], none],
  ["the newest text of an interrupted turn", "done", "claude", [text("Reading maps."), tool, text("Halfway there."), tool], "Halfway there."],
  ["no earlier turn after one without text", "done", "claude", [text("Private.", "commentary"), tool], none],
])("R speaks %s (%s %s helper)", async (_, state, harness, parts, spoken) => {
  await using f = await fixture("watch", "", undefined, harness);
  await f.status(state, state === "done" ? 1 : undefined);
  f.page.turns.push(turn("user", "Chart the southern sky", "3"));
  if (parts.length) f.page.turns.push({ role: "assistant", ts: "4", parts });
  replay(f);
  await until(f.closed);
  expect(f.requests.map(r => r.text).join(" ")).toBe(spoken === none ? "" : spoken);
  expect(f.frames.at(-1)).toMatchObject({ confirm_id: "replay-1", final: true, error: spoken === none ? none : "" });
  expect(f.fake.log.frames.some(x => x.type === "submit")).toBeFalse();
});

test.each(["claude", "codex"])("R speaks the newest text before a %s Stopped divider", async harness => {
  await using f = await fixture("", "", undefined, harness);
  f.answer(text("Halfway there."), tool);
  const stopped = { kind: "notice", text: "Stopped", source: "stopped" };
  f.page.turns.push({ role: "user", ts: "5", parts: [stopped] });
  replay(f);
  await until(f.closed);
  expect(f.said()).toEqual(["Halfway there."]);
});

test("R has nothing to play when a working agent has written nothing", async () => {
  await using f = await fixture();
  await f.status("working");
  f.page.turns = [turn("user", "Sky?", "1")];
  replay(f);
  await until(f.closed);
  expect(f.requests).toBeEmpty();
  expect(f.frames.at(-1)).toMatchObject({ final: true, error: none });
});

test("R plays once to the end while the agent writes more and finishes", async () => {
  await using f = await fixture("", "", undefined, "claude");
  await f.status("working");
  const reply = f.answer(text("Halfway there."), tool);
  const gate = f.hold(synthesis);
  replay(f);
  await until(() => !!gate.signal);
  reply.parts.push(text("Now the tests."), tool);
  await f.status("working");
  reply.parts.push(text("Chart finished.", "final_answer"));
  await f.status("done", 1);
  expect(gate.signal?.aborted).toBeFalse();
  gate.resolve(speech());
  await until(f.closed);
  await f.status("idle");
  expect(f.said()).toEqual(["Halfway there."]);
  expect(f.paths.filter(p => p === synthesis)).toHaveLength(1);
});

test("talk.begin pre-opens submit socket without attaching, and voiced attach overlaps baseline read", async () => {
  await using f = await fixture("", "bound");
  const baseline = f.hold(history);
  f.card.action({ type: "talk.begin", agent_key: f.agent.key, stamp: f.agent.previewStamp!, clip_id: 1, voice: "anna" });
  await until(() => f.fake.connections() >= 1);
  expect(f.fake.log.frames.filter(x => x.type === "attach" || x.type === "submit")).toBeEmpty();

  f.card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
  await until(() => !!baseline.signal);
  await until(() => f.fake.log.frames.some(x => x.type === "attach" && x.pane_id === "helper"));
  expect(f.fake.log.frames.some(x => x.type === "submit")).toBeFalse();

  baseline.resolve(Response.json(f.page));
  await until(() => f.frames.some(x => x.type === "voice.end"));
  expect(f.frames.find(x => x.type === "voice.end")).toMatchObject({ error: "" });
  expect(f.fake.log.frames.filter(x => x.type === "attach")).toHaveLength(1);
  expect(f.fake.log.frames.filter(x => x.type === "submit")).toHaveLength(1);
});

test("failed transcription closes the pre-warmed submit socket without leaking connections", async () => {
  await using f = await fixture("", "bound");
  const transcript = f.hold(stt);
  f.card.action({ type: "talk.begin", agent_key: f.agent.key, stamp: f.agent.previewStamp!, clip_id: 1, voice: "anna" });
  await until(() => f.fake.connections() >= 1);
  f.card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
  await until(() => !!transcript.signal);
  transcript.resolve(new Response("boom", { status: 500 }));
  await until(() => f.frames.some(x => x.type === "voice.end"));
  expect(f.frames.find(x => x.type === "voice.end")).toMatchObject({ error: expect.stringMatching(/\S/) });
  await until(() => f.fake.connections() === 0);
});

test("speech.replay wakes engine immediately, overlaps before and history, and aborts history if before fails", async () => {
  await using f = await fixture("", "bound");
  const passive = f.hold("/api/session/passive");
  const conv = f.hold(history);
  f.card.action({ type: "speech.replay", agent_key: f.agent.key, stamp: f.agent.previewStamp!, confirm_id: "replay-par", voice: "eve" });
  await until(() => !!passive.signal && !!conv.signal);
  expect(f.engine.wakes).toBe(1);
  expect(f.engine.wakeVoices).toEqual(["eve"]);
  // Fail the occupant check: conversation read must be aborted and nothing spoken.
  passive.resolve(new Response(null, { status: 500 }));
  await until(() => Boolean(conv.signal?.aborted));
  conv.reject(Error("aborted"));
  await until(() => f.frames.some(x => x.type === "voice.reply.text" && x.confirm_id === "replay-par" && x.final));
  expect(f.requests).toBeEmpty();
  expect(f.frames.at(-1)).toMatchObject({ confirm_id: "replay-par", error: "Voice unavailable", final: true });
});

test("speech.replay reuses shared desk preview ETag cache for a 1-RTT 304 hit without after check", async () => {
  const owner = new AbortController(), initial = new AbortController();
  const page = {
    source: "claude-transcript",
    history_id: "lead-chat",
    turns: [turn("user", "Sky?", "1"), { role: "assistant", ts: "2", parts: [text("Latest working update."), tool] }],
  };
  const fake = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster: [{ pane: "lead", status: "working", conversation: "lead-chat", agent: "claude" }] }] });
  const paths: string[] = [];
  let notModified = 0;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    paths.push(url.pathname);
    if (url.pathname === history) {
      const body = JSON.stringify(page), etag = `"${Bun.hash(body)}"`;
      if (new Headers(init?.headers).get("if-none-match") === etag) {
        notModified++;
        return new Response(null, { status: 304, headers: { etag } });
      }
      return new Response(body, { headers: { "content-type": "application/json", etag } });
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  try {
    const config = { url: fake.url, fetchImpl };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
    const frames: Record<string, unknown>[] = [], requests: SpeechRequest[] = [];
    const engine = stubEngine(req => { requests.push(req); return speech(); });
    const preview = deskPreviews(config, f => frames.push(f), owner.signal, () => world);
    const card = deskCard(config, { via: "vps", host: (p, init) => fetchImpl(fake.url + p, init) },
      focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
      e => { world = reduce(world, e).model; }, () => {}, engine, undefined, preview.shared);
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
    const lead = Object.values(world.agents)[0]!;
    await preview({ id: "desk-1", agent_key: lead.key });
    paths.length = 0;
    card.action({ type: "speech.replay", agent_key: lead.key, stamp: lead.previewStamp!, confirm_id: "replay-304", voice: "george" });
    await until(() => frames.some(x => x.type === "voice.reply.text" && x.confirm_id === "replay-304" && x.final));
    expect(notModified).toBe(1);
    // Only one passive occupant check (before); post-read after is skipped on 304.
    expect(paths.filter(p => p === "/api/session/passive")).toHaveLength(1);
    expect(requests).toEqual([{ text: "Latest working update.", voice: "george" }]);
  } finally { owner.abort(); await fake.close(); }
});

test("early answer wakes immediately on activity notification instead of waiting 1000ms and exposes speechWatch", async () => {
  await using f = await fixture("", "", undefined, "claude");
  expect(f.card.speechWatch()).toBeUndefined();
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  expect(f.card.speechWatch()).toMatchObject({ machineId: "local", paneId: "helper", key: f.agent.key });
  await f.status("working");
  const t0 = performance.now();
  f.answer(text("Instant early reply."), tool);
  f.card.notify(f.agent.key, "changed");
  await until(() => f.said().length === 1, 800);
  expect(performance.now() - t0).toBeLessThan(600);
  expect(f.said()).toEqual(["Instant early reply."]);
  f.card.action({ type: "voice.cancel" });
  expect(f.card.speechWatch()).toBeUndefined();
});

test("complete wakes immediately on activity notification after an unflushed done read and reuses verified pane", async () => {
  await using f = await fixture("", "", undefined, "claude");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  await f.status("working");
  f.paths.length = 0;
  // Let Attempt #1 hit the stale transcript (304 against baseline ETag).
  await f.status("done", 1);
  expect(f.requests).toBeEmpty();
  const passiveAfterAttempt1 = f.paths.filter(p => p === "/api/session/passive").length;
  expect(passiveAfterAttempt1).toBe(1); // 304 skipped after!
  const t0 = performance.now();
  f.answer(text("Flushed on push.", "final_answer"));
  f.card.notify(f.agent.key, "changed");
  await until(f.closed, 800);
  expect(performance.now() - t0).toBeLessThan(400);
  expect(f.requests).toEqual([{ text: "Flushed on push.", voice: "anna" }]);
  // Attempt #2 reused Attempt #1's verified before pane and ran only after (1 more passive check, not 2).
  expect(f.paths.filter(p => p === "/api/session/passive").length).toBe(passiveAfterAttempt1 + 1);
});

test("noisy delta bursts during complete do not burn the settle budget before the final arrives", async () => {
  await using f = await fixture("", "", undefined, "claude");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  const wakesBefore = f.engine.wakes;
  await f.status("working");
  await f.status("done", 1);
  // complete() wakes the engine ahead of the read so long-task idled engines overlap boot.
  expect(f.engine.wakes).toBeGreaterThan(wakesBefore);
  // Flood 15 rapid delta notifications while the transcript is still stale.
  for (let i = 0; i < 15; i++) {
    f.card.notify(f.agent.key, "delta");
    await Bun.sleep(15);
  }
  expect(f.requests).toBeEmpty();
  expect(f.closed()).toBeFalse();
  // Once the final lands, complete() is still alive and speaks it.
  f.answer(text("Survived delta storm.", "final_answer"));
  f.card.notify(f.agent.key, "changed");
  await until(f.closed, 1500);
  expect(f.requests).toEqual([{ text: "Survived delta storm.", voice: "anna" }]);
});

test("shared 304 cache hit preserves skewed host clock accuracy for sentSince", async () => {
  const owner = new AbortController(), initial = new AbortController();
  let page: Record<string, unknown> = { source: "scrollback", turns: [], unavailable: "not_found" };
  const fake = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster: [{ pane: "lead", status: "idle", conversation: "", agent: "agy" }] }] });
  let notModified = 0;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    if (url.pathname === history) {
      const body = JSON.stringify(page), etag = `"${Bun.hash(body)}"`;
      if (new Headers(init?.headers).get("if-none-match") === etag) {
        notModified++;
        return new Response(null, { status: 304, headers: { etag } });
      }
      return new Response(body, { headers: { "content-type": "application/json", etag } });
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  try {
    const config = { url: fake.url, fetchImpl };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
    const frames: Record<string, unknown>[] = [], requests: SpeechRequest[] = [];
    const engine = stubEngine(req => { requests.push(req); return speech(); });
    const preview = deskPreviews(config, f => frames.push(f), owner.signal, () => world);
    const card = deskCard(config, { via: "vps", host: (p, init) => fetchImpl(fake.url + p, init) },
      focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
      e => { world = reduce(world, e).model; }, () => {}, engine, undefined, preview.shared);
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
    const lead = Object.values(world.agents)[0]!;
    card.action({ type: "talk.begin", agent_key: lead.key, stamp: lead.previewStamp!, clip_id: 1, voice: "anna" });
    card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    await until(() => frames.some(x => x.type === "voice.end"));
    // Populate shared cache via desk preview with a 20s-old copy under skewed hostClock.
    page = {
      source: "agy-transcript", history_id: "h-old", server_time: hostClock(),
      turns: [turn("user", "Chart the southern sky", hostClock(-20000)), turn("assistant", "Stale.", hostClock(-19000))],
    };
    const done1 = { type: "pane-status" as const, pane_id: "lead", agent_status: "done" as const, finish_id: 1 };
    fake.emit(done1);
    world = reduce(world, { kind: "frame", at: 1, machineId: "local", frame: done1 }).model;
    await preview({ id: "p-old", agent_key: lead.key });
    card.sync();
    await Bun.sleep(100);
    expect(notModified).toBeGreaterThanOrEqual(1);
    expect(requests).toBeEmpty();
    // Now populate shared cache with a fresh answer via desk preview; complete() gets a 304 and still accepts it.
    page = {
      source: "agy-transcript", history_id: "h-fresh", server_time: hostClock(),
      turns: [turn("user", "Chart the southern sky", hostClock()), turn("assistant", "Fresh via 304.", hostClock())],
    };
    const done2 = { type: "pane-status" as const, pane_id: "lead", agent_status: "done" as const, finish_id: 2 };
    fake.emit(done2);
    world = reduce(world, { kind: "frame", at: 2, machineId: "local", frame: done2 }).model;
    await preview({ id: "p-fresh", agent_key: lead.key });
    card.sync();
    await until(() => requests.length === 1);
    expect(requests).toEqual([{ text: "Fresh via 304.", voice: "anna" }]);
  } finally { owner.abort(); await fake.close(); }
});

test("slow occupant check does not bias cached clock offset and speak a pre-submit reply on 304", async () => {
  const owner = new AbortController(), initial = new AbortController();
  let page: Record<string, unknown> = { source: "scrollback", turns: [], unavailable: "not_found" };
  const fake = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster: [{ pane: "lead", status: "idle", conversation: "", agent: "agy" }] }] });
  let slowPassive = false;
  let notModified = 0;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    if (slowPassive && url.pathname.endsWith("/session/passive")) {
      slowPassive = false;
      await Bun.sleep(1800);
      init?.signal?.throwIfAborted();
    }
    if (url.pathname === history) {
      const body = JSON.stringify(page), etag = `"${Bun.hash(body)}"`;
      if (new Headers(init?.headers).get("if-none-match") === etag) {
        notModified++;
        return new Response(null, { status: 304, headers: { etag } });
      }
      return new Response(body, { headers: { "content-type": "application/json", etag } });
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  try {
    const config = { url: fake.url, fetchImpl };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event)).model; initial.abort(); }, () => {}, undefined, config);
    const frames: Record<string, unknown>[] = [], requests: SpeechRequest[] = [];
    const engine = stubEngine(req => { requests.push(req); return speech(); });
    const card = deskCard(config, { via: "vps", host: (p, init) => fetchImpl(fake.url + p, init) },
      focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
      e => { world = reduce(world, e).model; }, () => {}, engine);
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
    const lead = Object.values(world.agents)[0]!;
    card.action({ type: "talk.begin", agent_key: lead.key, stamp: lead.previewStamp!, clip_id: 1, voice: "anna" });
    card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    await until(() => frames.some(x => x.type === "voice.end"));
    // Transcript appears with a reply to the same prompt from 2.6 s before submission.
    page = {
      source: "agy-transcript", history_id: "h-prior", server_time: hostClock(),
      turns: [turn("user", "Chart the southern sky", hostClock(-2600)), turn("assistant", "Old reply.", hostClock(-2500))],
    };
    const working = { type: "pane-status" as const, pane_id: "lead", agent_status: "working" as const };
    fake.emit(working);
    world = reduce(world, { kind: "frame", at: 1, machineId: "local", frame: working }).model;
    // Delay only the pre-read occupant check on the early read so history lands 1.8 s earlier.
    slowPassive = true;
    card.sync();
    card.notify(lead.key, "changed");
    await Bun.sleep(2100);
    expect(requests).toBeEmpty();
    // Final completion gets a 304 hit from the cached early read and must still reject the old reply.
    const done = { type: "pane-status" as const, pane_id: "lead", agent_status: "done" as const, finish_id: 1 };
    fake.emit(done);
    world = reduce(world, { kind: "frame", at: 2, machineId: "local", frame: done }).model;
    card.sync();
    await Bun.sleep(400);
    expect(notModified).toBeGreaterThanOrEqual(1);
    expect(requests).toBeEmpty();
  } finally { owner.abort(); await fake.close(); }
}, 10000);

test("speculative synthesis overlaps post-read verification without emitting IPC or PCM until verified", async () => {
  for (const mode of ["replay", "early", "final"] as const) {
    await using f = await fixture("", "bound", undefined, "claude");
    if (mode !== "replay") {
      expect(await f.talk("anna")).toMatchObject({ error: "" });
      await f.status("working");
    }
    f.frames.length = 0;
    f.packets.length = 0;
    f.requests.length = 0;
    f.paths.length = 0;

    if (mode === "early") {
      f.answer(text("First early sentence. Second early sentence."), tool);
    } else if (mode === "final") {
      f.answer(text("First final sentence. Second final sentence.", "final_answer"));
    } else {
      f.page.turns = [turn("user", "Sky?", "1"), turn("assistant", "First replay sentence. Second replay sentence.", "2")];
    }

    const conv = f.hold(history);
    if (mode === "replay") replay(f);
    else if (mode === "early") f.card.notify(f.agent.key, "changed");
    else await f.status("done", 1);

    await until(() => !!conv.signal);
    // Ensure the pre-read occupant check completed so the next passive hold intercepts `after`.
    await until(() => f.paths.filter(p => p === "/api/session/passive").length >= 1);
    const after = f.hold("/api/session/passive");
    conv.resolve(Response.json(f.page));

    // Local synthesis for chunk 0 must start and finish buffering WHILE `after` is still pending.
    await until(() => !!after.signal && f.requests.length === 1);
    await Bun.sleep(25);
    expect(f.requests).toEqual([{
      text: mode === "replay" ? "First replay sentence." : mode === "early" ? "First early sentence." : "First final sentence.",
      voice: "anna",
    }]);
    // Zero text frames and zero binary PCM packets may escape before `after` resolves.
    expect(f.frames).toBeEmpty();
    expect(f.packets).toBeEmpty();

    // Release `after`: buffered chunk 0 flushes in header -> PCM -> final order, followed by chunk 1.
    const realPassive = await fetch(`${f.fake.url}/api/session/passive?targets=1`);
    after.resolve(realPassive);
    if (mode === "early") await until(() => f.frames.some(x => x.type === "voice.reply.text" && x.final && x.text === "" && x.more === true));
    else await until(f.closed);

    const expected = mode === "replay"
      ? ["First replay sentence.", "Second replay sentence."]
      : mode === "early"
      ? ["First early sentence.", "Second early sentence."]
      : ["First final sentence.", "Second final sentence."];
    expect(f.requests.map(r => r.text)).toEqual(expected);
    const spokenFrames = f.frames.filter(x => x.type === "voice.reply.text" && x.text);
    expect(spokenFrames.map(x => [x.text, x.final])).toEqual([
      [expected[0], false], [expected[0], true],
      [expected[1], false], [expected[1], true],
    ]);
    const sentenceIds = spokenFrames.filter(x => x.final).map(x => Number(x.sentence_id));
    expect(f.packets.map(p => [p.readUInt32LE(0), p.readUInt32LE(4), p.readUInt32LE(8), p.readUInt32LE(12)])).toEqual([
      [1, sentenceIds[0]!, 0, 2],
      [1, sentenceIds[1]!, 0, 2],
    ]);
  }
});

test.each(["replay", "early", "final"] as const)("post-read verification failure aborts speculative %s synthesis and leaks no IPC or PCM", async mode => {
  await using f = await fixture("", "bound", undefined, "claude");
  if (mode !== "replay") {
    expect(await f.talk("anna")).toMatchObject({ error: "" });
    await f.status("working");
  }
  f.frames.length = 0;
  f.packets.length = 0;
  f.requests.length = 0;
  f.paths.length = 0;

  if (mode === "early") f.answer(text("Unverified early."), tool);
  else if (mode === "final") f.answer(text("Unverified final.", "final_answer"));
  else f.page.turns = [turn("user", "Sky?", "1"), turn("assistant", "Unverified replay.", "2")];

  const conv = f.hold(history);
  const synth = f.hold(synthesis);
  if (mode === "replay") replay(f);
  else if (mode === "early") f.card.notify(f.agent.key, "changed");
  else await f.status("done", 1);

  await until(() => !!conv.signal && f.paths.filter(p => p === "/api/session/passive").length >= 1);
  const after = f.hold("/api/session/passive");
  conv.resolve(Response.json(f.page));

  await until(() => !!after.signal && !!synth.signal);
  expect(synth.signal?.aborted).toBeFalse();
  expect(f.frames).toBeEmpty();
  expect(f.packets).toBeEmpty();

  // Reject post-read verification: speculative synthesis must abort immediately and emit no candidate IPC/PCM.
  after.resolve(new Response(null, { status: 500 }));
  await until(() => Boolean(synth.signal?.aborted));
  synth.reject(Error("aborted"));
  await Bun.sleep(40);

  expect(f.packets).toBeEmpty();
  if (mode === "replay") {
    expect(f.frames).toEqual([expect.objectContaining({ type: "voice.reply.text", text: "", final: true, error: "Voice unavailable" })]);
  } else {
    expect(f.frames).toBeEmpty();
  }
});

test("voice.cancel during held post-read check aborts speculative synthesis with zero IPC or PCM", async () => {
  await using f = await fixture("", "bound", undefined, "claude");
  f.frames.length = 0;
  f.packets.length = 0;
  f.paths.length = 0;
  const conv = f.hold(history);
  const synth = f.hold(synthesis);
  replay(f);

  await until(() => !!conv.signal && f.paths.filter(p => p === "/api/session/passive").length >= 1);
  const after = f.hold("/api/session/passive");
  conv.resolve(Response.json(f.page));

  await until(() => !!after.signal && !!synth.signal);
  f.card.action({ type: "voice.cancel" });
  expect(synth.signal?.aborted).toBeTrue();
  expect(after.signal?.aborted).toBeTrue();
  synth.reject(Error("aborted"));
  after.reject(Error("aborted"));
  await Bun.sleep(30);
  expect(f.frames).toBeEmpty();
  expect(f.packets).toBeEmpty();
});

test("mid-stream speculative failure before post-read resolves emits no truncated PCM", async () => {
  await using f = await fixture("", "bound", undefined, "claude");
  f.frames.length = 0;
  f.packets.length = 0;
  f.paths.length = 0;
  const conv = f.hold(history);
  const synth = f.hold(synthesis);
  replay(f);

  await until(() => !!conv.signal && f.paths.filter(p => p === "/api/session/passive").length >= 1);
  const after = f.hold("/api/session/passive");
  conv.resolve(Response.json(f.page));

  await until(() => !!after.signal && !!synth.signal);
  // Deliver a valid WAV header + 48,000 PCM bytes (3 packets) to the reader, then fail before `after` resolves.
  const wav = await speech(Buffer.alloc(48000, 1)).bytes();
  let pulls = 0;
  let injectedError = false;
  synth.resolve(new Response(new ReadableStream({
    pull(controller) {
      pulls++;
      if (pulls === 1) controller.enqueue(wav);
      else {
        injectedError = true;
        controller.error(new Error("engine crashed"));
      }
    },
  })));
  await until(() => injectedError);
  await Bun.sleep(25);
  expect(f.frames).toBeEmpty();
  expect(f.packets).toBeEmpty();

  const realPassive = await fetch(`${f.fake.url}/api/session/passive?targets=1`);
  after.resolve(realPassive);
  await until(() => f.frames.some(x => x.type === "voice.reply.text" && x.final));
  // No partial PCM or final:false header escaped from the already-failed speculative stream.
  expect(f.packets).toBeEmpty();
  expect(f.frames).toEqual([expect.objectContaining({ type: "voice.reply.text", text: "Old.", final: true, error: "Voice unavailable" })]);
});

test("a reused-before retry and its recovery read after HTTP 500 do not speculate while post-read is pending", async () => {
  await using f = await fixture("", "bound", undefined, "claude");
  expect(await f.talk("anna")).toMatchObject({ error: "" });
  await f.status("working");
  await f.status("done", 1);
  f.frames.length = 0;
  f.packets.length = 0;
  f.requests.length = 0;
  f.paths.length = 0;

  f.answer(text("Recovered final.", "final_answer"));
  const reusedAfter = f.hold("/api/session/passive");
  f.card.notify(f.agent.key, "changed");
  await until(() => !!reusedAfter.signal);
  await Bun.sleep(20);
  expect(f.requests).toBeEmpty();

  const recoveryConv = f.hold(history);
  reusedAfter.resolve(new Response(null, { status: 500 }));
  await until(() => !!recoveryConv.signal && f.paths.filter(p => p === "/api/session/passive").length >= 2);
  const recoveryAfter = f.hold("/api/session/passive");
  recoveryConv.resolve(Response.json(f.page));

  await until(() => !!recoveryAfter.signal);
  await Bun.sleep(25);
  expect(f.requests).toBeEmpty();
  expect(f.frames).toBeEmpty();
  expect(f.packets).toBeEmpty();

  recoveryAfter.resolve(await fetch(`${f.fake.url}/api/session/passive?targets=1`));
  await until(f.closed);
  expect(f.requests).toEqual([{ text: "Recovered final.", voice: "anna" }]);
  expect(f.said()).toEqual(["Recovered final."]);
  expect(f.packets).toHaveLength(1);
});

test("speculative synthesis on unbound Codex visible fallback flushes on match and discards on revision drift", async () => {
  for (const drift of [false, true]) {
    await using f = await fixture("unreadable");
    f.show("› Sky?", "", "• Old.", "", "  Worked for 2s • 1:20 PM");
    expect(await f.talk("anna")).toMatchObject({ error: "" });
    await f.status("working");
    f.frames.length = 0;
    f.packets.length = 0;
    f.requests.length = 0;
    f.paths.length = 0;
    f.show("› Chart the southern sky", "", "• Visible reply ready.", "", "  Worked for 3s • 1:25 PM");

    const readGate = f.hold("/api/pane/read");
    await f.status("done", 1);
    await until(() => !!readGate.signal);
    const after = f.hold("/api/session/passive");
    const realRead = await fetch(`${f.fake.url}/api/pane/read?pane_id=helper&source=visible&format=text`);
    readGate.resolve(realRead);

    await until(() => !!after.signal && f.requests.length === 1);
    expect(f.frames).toBeEmpty();
    expect(f.packets).toBeEmpty();

    if (drift) f.fake.repaint("helper");
    after.resolve(await fetch(`${f.fake.url}/api/session/passive?targets=1`));
    if (drift) {
      await Bun.sleep(60);
      expect(f.frames).toBeEmpty();
      expect(f.packets).toBeEmpty();
      f.card.action({ type: "voice.cancel" });
    } else {
      await until(f.closed);
      expect(f.said()).toEqual(["Visible reply ready."]);
      expect(f.packets).toHaveLength(1);
    }
  }
});
