import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { startFakeOvis } from "../fake-ovis";
import { speech } from "../fake-ovis/voice";
import { emptyWorld, reduce, type AgentRecord } from "../../src/model";
import { deskCard } from "../../src/ipc/card";
import { speechChunks, speechText } from "../../src/ovis/extensions/speech";
import { focusedTerminal } from "../../src/terminal/focus";
import { snapshot } from "../fake-ovis/scenario";
import { machine, row } from "../model/roster";

async function until(done: () => boolean, timeoutMs = 1500) {
  for (let i = 0; i < timeoutMs / 5 && !done(); i++) await Bun.sleep(5);
  expect(done()).toBeTrue();
}

const png = Buffer.from("89504e470d0a1a0a", "hex");

async function imageDesk(options: Parameters<typeof startFakeOvis>[1] = {}, id = "local") {
  const pane = { pane: "p1", conversation: "orbit", confirmed: false, status: "idle" as const };
  const fake = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster: [pane] }] }, {
    machines: () => ({ machines: [{ id, kind: id === "local" ? "local" : "ssh", name: id, state: "connected",
      enabled: true, error: null, snapshot: snapshot([pane], 1) }] }), ...options,
  });
  const world = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [{ ...machine([row({ target: null })]), id }] }).model;
  const agent_key = Object.keys(world.agents)[0]!;
  const config = { url: fake.url };
  const controller = new AbortController();
  const terminal = focusedTerminal(config, frame => { if (frame.type === "terminal.state") card.sync(); }, () => false);
  const ends: Record<string, unknown>[] = [];
  const card = deskCard(config, { via: "off" }, terminal, frame => { if (frame.type === "image.end") ends.push(frame); },
    controller.signal, () => world, () => {}, () => {});
  terminal(world, agent_key);
  card.focus(agent_key);
  card.action({ type: "terminal.begin", agent_key });
  await until(() => !!terminal.inputId(agent_key));
  const grant = { agent_key, input_id: terminal.inputId(agent_key)! };
  const begin = (clip_id: number, input_id = grant.input_id) => card.action({ type: "image.begin", agent_key, input_id, clip_id });
  const paste = (id: number) => card.action({ type: "image.paste", id, png });
  return { ...fake, card, controller, ends, begin, paste, grant, agent: world.agents[agent_key]!,
    writes: () => fake.log.frames.filter(f => ["input", "insert", "keys", "submit"].includes(f.type)),
    async [Symbol.asyncDispose]() { controller.abort(); terminal.dispose(); await fake.close(); } };
}

for (const id of ["local", "sky"]) test(`image paste uploads to ${id} and inserts exactly once without submitting`, async () => {
  const bodies: unknown[] = [];
  await using h = await imageDesk({ async paneImage(machine, request) {
    bodies.push([machine, await request.json()]);
    return Response.json({ path: `/tmp/${machine}.png` });
  } }, id);
  h.paste(1);
  h.begin(1); h.paste(1);
  h.begin(2, "stale"); h.paste(2);
  h.begin(3); h.paste(3); h.paste(3);
  h.card.action({ type: "terminal.key", ...h.grant, key: "Enter", text: "", ctrl: false, alt: false, shift: false });
  await until(() => h.ends.some(e => e.clip_id === 3));
  expect(h.ends).toMatchObject([{ clip_id: 1, error: expect.stringMatching(/.+/) }, { clip_id: 1, error: expect.stringMatching(/.+/) },
    { clip_id: 2, error: expect.stringMatching(/.+/) }, { clip_id: 3, error: "" }]);
  expect(h.log.requests.filter(r => r.endsWith("/pane/image"))).toEqual([`POST /api/${id === "local" ? "" : "machines/sky/"}pane/image`]);
  expect(bodies).toEqual([[id, { pane_id: "p1", content_type: "image/png", data_base64: png.toString("base64") }]]);
  expect(h.writes()).toMatchObject([{ type: "insert", pane_id: "p1", text: `@/tmp/${id}.png ` }]);
});

for (const reason of ["focus", "blur", "grant", "prompt", "blocked", "abort"]) test(`image paste aborts on ${reason}`, async () => {
  let request: Request | undefined;
  const upload = Promise.withResolvers<Response>();
  await using h = await imageDesk({ paneImage(_, req) { request = req; return upload.promise; } });
  h.begin(5); h.paste(5);
  try {
    await until(() => !!request);
    if (reason === "focus") h.card.focus(null);
    if (reason === "blur") h.card.action({ type: "image.cancel", clip_id: 5 });
    if (reason === "abort") h.controller.abort();
    if (reason === "grant") h.card.action({ type: "terminal.end", agent_key: h.grant.agent_key });
    if (reason === "prompt") h.agent.pendingPrompt = true;
    if (reason === "blocked") h.agent.attention = "blocked";
    h.card.sync();
    await until(() => !!request?.signal.aborted);
    expect(h.ends).toMatchObject([{ clip_id: 5, error: expect.stringMatching(/.+/) }]);
    expect(h.writes()).toBeEmpty();
  } finally { upload.resolve(Response.json({ path: "/late.png" })); }
});

for (const problem of ["upload", "path", "terminal-insert"]) test(`image paste reports ${problem} failure without typing`, async () => {
  await using h = await imageDesk({ terminalInsert: problem !== "terminal-insert", paneImage: () => problem === "upload"
    ? new Response("private", { status: 503 }) : Response.json({ path: problem === "path" ? " " : "/ok.png" }) });
  h.begin(1); h.paste(1);
  await until(() => !!h.ends.length);
  expect(h.ends[0]).toMatchObject({ clip_id: 1, error: expect.stringMatching(problem === "terminal-insert" ? /insert/i : /upload/i) });
  expect(h.writes()).toBeEmpty();
});

const visibleAnswers: Record<string, string> = {
  "unbound-visible-slash": "Use Ctrl+Shift+S to toggle spoken replies on/off.",
  "unbound-visible-list": "Here’s what you’ll see:\n\n• 🔊 Spoken replies on\n• 🔇 Spoken replies off",
  "unbound-visible-short": "✅",
  "unbound-visible-long": "Password: synthetic\n\nYour PIN is 1234. Your passcode is 4321.\nYour verification code is 123 456. Your one-time login code is 1234.\n\n"
    + "Working with [links](https://example.org) and /paths\n```\n    x = 42\n```\n" + "a".repeat(70_000),
  "unbound-visible-timer": "Here you go.",
  "unbound-visible-timer-short": "Worked for 3s",
  "unbound-visible-ran-prose": "Ran all 42 tests. Everything passed.",
  "unbound-visible-timer-minutes": "Here you go.\nWorked for 3s\n\nPassword: synthetic / literal",
  "unbound-visible-literal-timer": "Literal status:\nWorked for 3s",
  "unbound-seated-pi": "Literal status:\n\nWorked for 3s\n\n• on/off",
};
const footers: Record<string, string> = {
  "unbound-visible-timer": "3s",
  "unbound-visible-timer-short": "<1s • 11:19",
  "unbound-visible-ran-prose": "5s • 1:32 PM",
  "unbound-visible-timer-minutes": "2m 14s • 7:05 PM",
};

for (const scenario of [
  "unbound-visible", "unbound-visible-400", "unbound-visible-1200", ...Object.keys(visibleAnswers),
  "speech-interrupt", "speech-interrupt-pending",
  "speech-interrupt-follow-typed", "speech-interrupt-follow-dictated",
  "unbound-visible-follow-typed", "unbound-visible-follow-dictated",
  "upstream-no-speech", "send-errors", "unconfirmed-identity", "prompt-card", "session-switch", "helper",
]) {
  test(`${scenario}: authenticated native input and terminal-bound voice`, async () => {
    const turns: unknown[] = [];
    let cancelled = false;
    const finished = { pane: "p1", conversation: "orbit", status: "done" as const, finish_id: 7 };
    const activity = scenario === "unbound-visible-1200" ? "    ▸ 9 tool calls · Viewed image\n\n" : "";
    const divider = activity ? "▸ Worked for 2s\n\n" : "";
    let visible = `› Sky?\n\n${activity}• Working (1s • esc to interrupt)\n\n›\n\n  GPT-5 high`;
    let recovery = scenario === "unbound-visible-list";
    const pi = scenario === "unbound-seated-pi";
    const unbound = { pane: "p1", conversation: "", ...(pi && { agent: "pi" }) };
    const visibleOnly = scenario.startsWith("unbound-visible");
    const follow = scenario.includes("-follow-");
    const unboundReply = visibleOnly || pi;
    const desk = unboundReply ? unbound : { pane: "p1", conversation: "orbit" };
    const requests: { voice: string; text: string }[] = [];
    const fake = await startFakeOvis(unboundReply || follow ? { runtime: "hc", steps: [
      { at_ms: 0, roster: [{ ...desk, status: "idle" }] },
      { at_ms: 1, roster: [{ ...desk, status: "working" }] },
      { at_ms: 2, roster: [{ ...desk, status: "done", finish_id: 1 }] },
    ] } : scenario === "helper" ? { runtime: "hc", steps: [
      { at_ms: 0, roster: [{ ...finished, parent_pane_id: "missing" }] },
      { at_ms: 1, roster: [{ ...finished, finish_id: 8 }] },
      { at_ms: 2, roster: [{ ...finished, conversation: "replacement", finish_id: 9 }] },
    ] } : scenario.startsWith("speech-interrupt") || scenario === "upstream-no-speech" ? "session-switch" : scenario, {
      speech: scenario !== "upstream-no-speech",
      manualReceipt: scenario === "send-errors" || scenario === "speech-interrupt-pending",
      visible: () => visible,
      conversation: () => visibleOnly ? { source: "scrollback", unavailable: "not_found", turns: [], recovery: recovery ? "waiting" : undefined }
        : { source: pi ? "pi-transcript" : "codex-transcript", history_id: "orbit", turns },
      async speak(request) {
        requests.push(await request.json() as { voice: string; text: string });
        if (unboundReply || follow) return speech();
        const bytes = await speech().bytes();
        return new Response(new ReadableStream({
          start(controller) { controller.enqueue(bytes.slice(0, 23)); controller.enqueue(bytes.slice(23)); },
          cancel() { cancelled = true; },
        }));
      },
    });
    const dir = await mkdtemp(`${tmpdir()}/world-input-`);
    await Bun.write(`${dir}/ovis-world/config.json`, JSON.stringify({ url: fake.url, transcribe_via: "vps" }));
    const child = Bun.spawn([process.execPath, `${import.meta.dir}/../../src/main.ts`], {
      env: { ...process.env, XDG_CONFIG_HOME: dir }, stdout: "pipe", stderr: "inherit",
    });
    try {
      const { value } = await child.stdout.getReader().read();
      const [, , port, token] = new TextDecoder().decode(value).trim().split(" ");
      const ws = new WebSocket(`ws://127.0.0.1:${port}`);
      const send = (type: string, data = {}) => ws.send(JSON.stringify({ v: 1, type, ...data }));
      ws.onopen = () => send("hello", { token, protocol: "ovis-world-ipc", major: 1, minor: 0, game_version: "test" });
      const messages: Record<string, unknown>[] = [];
      let row: AgentRecord | undefined;
      ws.onmessage = ({ data }) => {
        if (typeof data !== "string") return void messages.push({ type: "speech.chunk" });
        const frame = JSON.parse(data);
        if (frame.type === "heartbeat") send("heartbeat");
        if (frame.type === "world.snapshot") row = Object.values<AgentRecord>(frame.agents)[0];
        for (const op of frame.ops ?? []) if (op.collection === "agents" && op.value?.freshness === "live") row = op.value;
        messages.push(frame);
      };
      async function waitFor(type: string, timeoutMs?: number) {
        await until(() => messages.some(m => m.type === type), timeoutMs);
        return messages.splice(messages.findIndex(m => m.type === type), 1)[0]!;
      }
      await waitFor("welcome");
      await until(() => !!row?.capabilities.dictate);
      const agent_key = row!.key;
      const writes = () => fake.log.frames.filter(f => ["submit", "input", "keys", "insert"].includes(f.type));
      const uploads = () => fake.log.requests.filter(r => r.includes("/api/voice/transcribe"));
      const audio = await Bun.file(import.meta.dir + "/../voice/ready.wav").bytes();
      const clip = (id: number) => {
        const packet = Buffer.alloc(16 + audio.length);
        packet.writeUInt32LE(1); packet.writeUInt32LE(id, 4); packet.writeUInt32LE(1, 12); packet.set(audio, 16);
        ws.send(packet);
      };
      if (scenario === "prompt-card") fake.advance(100);
      send("focus.set", { agent_key });
      await until(() => fake.log.frames.some(f => f.type === "pty-ack"));
      expect(fake.log.frames.some(f => f.type === "role" && f.mode === "interact")).toBeFalse();
      send("terminal.begin", { agent_key });
      const state = await waitFor("terminal.state");
      if (scenario === "helper") {
        expect(row).toMatchObject({ helper: true, parentKey: null, attention: "done" });
        expect(state).toMatchObject({ agent_key, ready: true });
        expect(typeof state.input_id).toBe("string");
        const helperGrant = { agent_key, input_id: state.input_id };
        expect(await waitFor("desk.terminal.grid")).toMatchObject({ agent_key, cols: 80, rows: 24 });
        send("seen.share", { agent_key, finish: row!.finish });
        send("terminal.resize", { agent_key, cols: 160, rows: 48 });
        await until(() => fake.log.frames.some(f => f.type === "resize" && f.cols === 160 && f.rows === 48));
        expect(await waitFor("desk.terminal.grid")).toMatchObject({ agent_key, cols: 160, rows: 48 });
        send("speech.listen", { ...helperGrant, confirm_id: helperGrant.input_id, voice: "george" });
        send("terminal.key", { ...helperGrant, key: "", text: "Sky?", shift: false, alt: false, ctrl: false });
        await until(() => writes().length === 1);
        await Bun.sleep(25);
        send("terminal.key", { ...helperGrant, key: "Enter", text: "", shift: false, alt: false, ctrl: false });
        await until(() => writes().length === 2);
        turns.push({ role: "user", ts: "1", parts: [{ kind: "text", text: "Sky?" }] });
        fake.emit({ type: "pane-status", pane_id: "p1", agent_status: "working" });
        await until(() => fake.log.requests.some(r => r.includes("/api/pane/conversation")));
        await Bun.sleep(30);
        turns.push({ role: "assistant", ts: "2", parts: [{ kind: "text", text: "Helper reply." }] });
        fake.emit({ type: "pane-status", pane_id: "p1", agent_status: "idle" });
        expect(await waitFor("voice.reply.text")).toMatchObject({ agent_key, confirm_id: helperGrant.input_id, text: "Helper reply." });
        await waitFor("speech.chunk");
        send("speech.stop", { agent_key });
        await until(() => cancelled);
        send("voice.begin", { ...helperGrant, clip_id: 1 });
        clip(1);
        expect(await waitFor("voice.end")).toMatchObject({ clip_id: 1, error: "" });
        expect(writes().at(-1)).toMatchObject({ type: "insert", pane_id: "p1", text: "Chart the southern sky" });
        expect(fake.log.seen).toBeEmpty();
        fake.advance(2);
        await until(() => row?.finish?.id === 9);
        const replacement = { agent_key: row!.key };
        expect(replacement.agent_key).not.toBe(agent_key);
        expect(await waitFor("desk.terminal.grid")).toMatchObject(replacement);
        send("focus.set", replacement);
        send("seen.share", { ...replacement, finish: row!.finish });
        await until(() => fake.log.seen.length > 0);
        expect(fake.log.seen).toEqual([{ ...row!.finish, presented: "new" }]);
        send("bye");
        expect(await child.exited).toBe(0);
        return;
      }
      expect(state).toMatchObject({ agent_key, ready: true });
      expect(typeof state.input_id).toBe("string");
      const grant = { agent_key, input_id: state.input_id };
      const key = (key: string, text = "", shift = false) =>
        send("terminal.key", { ...grant, key, text, shift, alt: false, ctrl: false });
      const begin = (clip_id: number) => send("voice.begin", { ...grant, clip_id });
      const refused = async (clip_id: number) => {
        clip(clip_id);
        expect(await waitFor("voice.end")).toMatchObject({ clip_id, error: expect.stringMatching(/.+/) });
      };
      if (follow) {
        send("speech.listen", { ...grant, voice: "anna", confirm_id: "seat" });
        key("", "Sky?"); key("Enter");
        await until(() => writes().length === 2);
        turns.push({ role: "assistant", ts: "1", parts: [{ kind: "text", text: "Old." }] });
        visible = "› Sky?\n\n• Checking.\n\n›\n\n  GPT-5 high";
        fake.advance(1);
        await until(() => row?.attention === "working");
        await until(() => fake.log.requests.some(r => r.includes(visibleOnly ? "/pane/read" : "/pane/conversation")));
        if (scenario.endsWith("dictated")) {
          begin(1); clip(1);
          expect(await waitFor("voice.end")).toMatchObject({ clip_id: 1, error: "" });
          expect(writes().at(-1)).toMatchObject({ type: "insert" });
        } else key("", "Also?");
        key("Enter");
        await until(() => writes().length === 4);
        // Commentary can change after the working checkpoint and outlast done.
        visible = "› Sky?\n\n• Checking the forecast.\n\n›\n\n  GPT-5 high";
        fake.advance(1);
        await until(() => row?.attention === "done");
        await Bun.sleep(visibleOnly ? 2600 : 200);
        expect(requests).toBeEmpty();
        turns.push({ role: "assistant", ts: "2", parts: [{ kind: "text", phase: "final_answer", text: "Blue." }] });
        visible = "› Sky?\n\n• Checking.\n\n› Also?\n\n▸ Worked for 2s\n\n• Blue.\n\n›\n\n  GPT-5 high";
        await waitFor("speech.chunk", 3500);
        await until(() => messages.some(m => m.type === "voice.reply.text" && m.final));
        expect(requests).toEqual([{ voice: "anna", text: "Blue." }]);
        expect(messages.filter(m => m.type === "voice.reply.text" && m.final)).toMatchObject([
          { confirm_id: "seat", text: "Blue.", more: false, error: "" },
        ]);
      } else if (unboundReply) {
        expect(row).toMatchObject({ target: null, capabilities: { send: false } });
        send("speech.listen", { ...grant, voice: "anna", confirm_id: "seat" });
        key("", "Skyx"); key("Backspace"); key("", "?"); key("Enter");
        await until(() => writes().length === 4);
        fake.advance(1);
        await until(() => row?.attention === "working");
        await Bun.sleep(80);
        recovery = false;
        const answer = visibleAnswers[scenario];
        const delayMs = scenario === "unbound-visible-1200" ? 1200 : scenario === "unbound-visible-400" ? 400 : 150;
        // Exercise both a lingering commentary line and a final that is the first prose to appear.
        const provisional = answer ? `• ${answer.replaceAll("\n", "\n  ")}\n\n` : delayMs === 1200 ? "" : "• Checking the sky.\n\n";
        const timer = footers[scenario] ? `  Worked for ${footers[scenario]}\n\n\n` : "";
        visible = `› Sky?\n\n${activity}${divider}${provisional}${timer}› unsent draft\n\n  GPT-5 high`;
        if (pi) turns.push({ role: "user", ts: "1", parts: [{ kind: "text", text: "Sky?" }] },
          { role: "assistant", ts: "2", parts: [{ kind: "text", text: answer }] });
        fake.advance(1);
        await until(() => row?.attention === "done");
        if (answer) {
          const expected = speechChunks(speechText(answer));
          if (expected.length) {
            await waitFor("speech.chunk", 3500);
            await until(() => messages.some(m => m.type === "voice.reply.text" && m.final && !m.more));
          } else {
            await Bun.sleep(200);
          }
          expect(requests.map(r => r.text)).toEqual(expected);
          if (pi) expect(fake.log.requests.some(r => r.startsWith("GET /api/pane/read"))).toBeFalse();
          expect(requests.every(r => r.voice === "anna" && r.text.length <= 1000)).toBeTrue();
        } else {
          await Bun.sleep(delayMs);
          expect(requests).toBeEmpty();
          visible = `› Sky?\n\n${activity}${divider}• Blue.\n\n  Clear today.\n\n›\n\n  GPT-5 high`;
          expect(await waitFor("voice.reply.text", 3000)).toMatchObject({ agent_key, confirm_id: "seat", text: "Blue." });
          await waitFor("speech.chunk");
          await until(() => requests.length === 2);
          expect(requests).toEqual([{ voice: "anna", text: "Blue." }, { voice: "anna", text: "Clear today." }]);
        }
      } else if (scenario === "prompt-card") {
        await until(() => !!row?.pendingPrompt);
        begin(1); await refused(1);
        expect(messages.some(m => JSON.stringify(m).includes("constellation"))).toBeFalse();
        expect(writes()).toBeEmpty();
        expect(uploads()).toBeEmpty();
      } else if (scenario === "session-switch") {
        begin(1);
        send("heartbeat", { id: "latched" });
        await until(() => messages.some(m => m.id === "latched"));
        fake.advance(100);
        expect(await waitFor("terminal.state")).toMatchObject({ ready: false, input_id: "" });
        await refused(1);
        key("Enter");
        expect(uploads()).toBeEmpty();
        expect(writes()).toBeEmpty();
      } else if (scenario === "unconfirmed-identity") {
        expect(row!.target).toBeNull();
        await refused(1);
        begin(1); await refused(1);
        begin(2); send("voice.cancel"); await refused(2);
        send("voice.begin", { ...grant, clip_id: 3, input_id: "stale" }); await refused(3);
        begin(4); await refused(5);
        expect(uploads()).toBeEmpty();
        begin(6); clip(6);
        expect(await waitFor("voice.end")).toMatchObject({ clip_id: 6, error: "" });
        await refused(6);
        begin(6); await refused(6);
        expect(uploads()).toHaveLength(1);
        expect(writes()).toMatchObject([{ type: "insert", pane_id: "p1", text: "Chart the southern sky" }]);
        key("", "星"); key("Enter", "", true); key("Enter");
        await until(() => writes().length === 4);
        expect(writes().slice(1)).toMatchObject(["星", "\x1b\r", "\r"].map(text => ({ type: "input", text })));
        begin(7); send("focus.set", { agent_key: null }); await refused(7);
        expect(uploads()).toHaveLength(1);
      } else if (scenario === "send-errors") {
        begin(1); clip(1);
        await until(() => writes().length === 1);
        key("Enter");
        send("heartbeat", { id: "waiting" });
        await until(() => messages.some(m => m.id === "waiting"));
        expect(writes()).toHaveLength(1);
        const insert = writes()[0]!;
        if (insert.type !== "insert") throw Error("Not an insert");
        fake.emit({ type: "insert-result", pane_id: "p1", id: insert.id, ok: false, message: "private" });
        expect(await waitFor("voice.end")).toMatchObject({ clip_id: 1, error: expect.stringContaining("terminal") });
        key("Enter");
        await until(() => writes().length === 2);
        const enter = writes()[1]!;
        if (enter.type !== "input") throw Error("Not a key");
        fake.emit({ type: "input-result", pane_id: "p1", id: enter.id!, ok: false });
        expect(await waitFor("terminal.state")).toMatchObject({ ready: false });
        expect(writes()).toHaveLength(2);
        expect(fake.log.requests.some(r => r.startsWith("POST /api/speech"))).toBeFalse();
      } else if (scenario === "upstream-no-speech") {
        expect(row!.capabilities.speak).toBeFalse();
        send("speech.preview", { voice: "alba", confirm_id: "preview" });
        send("speech.listen", { ...grant, confirm_id: grant.input_id, voice: "alba" });
        key("", "Sky?");
        await until(() => writes().length === 1);
        await Bun.sleep(25);
        key("Enter");
        await until(() => writes().length === 2);
        turns.push({ role: "user", ts: "1", parts: [{ kind: "text", text: "Sky?" }] },
          { role: "assistant", ts: "2", parts: [{ kind: "text", text: "First. Second." }] });
        await Bun.sleep(300);
        expect(fake.log.requests.some(r => r.startsWith("POST /api/speech"))).toBeFalse();
        expect(messages.filter(f => f.type === "voice.reply.text" || f.type === "speech.chunk")).toBeEmpty();
        expect(JSON.stringify(messages)).not.toContain("Voice unavailable");
        expect(writes()).toHaveLength(2);
      } else {
        send("speech.listen", { ...grant, confirm_id: grant.input_id, voice: "george" });
        key("", "Sky?");
        await until(() => writes().length === 1);
        const acknowledge = (i: number) => {
          const frame = writes()[i]!;
          if (frame.type !== "input") throw Error("Not a key");
          fake.emit({ type: "input-result", pane_id: "p1", id: frame.id!, ok: true });
        };
        const pending = scenario === "speech-interrupt-pending";
        if (pending) acknowledge(0);
        await Bun.sleep(25);
        key("Enter");
        await until(() => writes().length === 2);
        if (pending) {
          send("speech.stop", { agent_key });
          send("heartbeat", { id: "stopped" });
          await until(() => messages.some(m => m.id === "stopped"));
          acknowledge(1);
        }
        turns.push({ role: "user", ts: "1", parts: [{ kind: "text", text: "Sky?" }] });
        fake.emit({ type: "pane-status", pane_id: "p1", agent_status: "working" });
        await until(() => row?.attention === "working");
        await Bun.sleep(40);
        fake.emit({ type: "pane-status", pane_id: "p1", agent_status: "done" });
        await Bun.sleep(50);
        turns.push({ role: "assistant", ts: "2", parts: [{ kind: "text", text: "First. Never requested." }] });
        if (pending) {
          await Bun.sleep(300);
        } else {
          expect(await waitFor("voice.reply.text")).toMatchObject({ confirm_id: grant.input_id, text: "First." });
          await waitFor("speech.chunk");
          send("speech.stop", { agent_key });
          await until(() => cancelled);
        }
        expect(fake.log.requests.filter(r => r.startsWith("POST /api/speech"))).toHaveLength(pending ? 0 : 1);
        expect(writes()).toHaveLength(2);
        expect(messages.filter(f => f.type === "voice.reply.text")).toBeEmpty();
      }
      expect(messages.some(m => m.type === "voice.transcript" || JSON.stringify(m).includes("Chart the southern sky"))).toBeFalse();
      expect(fake.log.frames.some(f => f.type === "submit" || f.type === "take-over")).toBeFalse();
      send("bye");
      expect(await child.exited).toBe(0);
    } finally {
      if (child.exitCode === null) child.kill();
      await child.exited;
      await fake.close();
      await rm(dir, { recursive: true });
    }
  });
}
