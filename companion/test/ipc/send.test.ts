import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { startFakeOvis } from "../fake-ovis";
import { speech } from "../fake-ovis/voice";
import type { AgentRecord } from "../../src/model";

async function until(done: () => boolean) {
  for (let i = 0; i < 300 && !done(); i++) await Bun.sleep(5);
  expect(done()).toBeTrue();
}

for (const scenario of ["speech-interrupt", "speech-interrupt-pending", "upstream-no-speech", "send-errors", "unconfirmed-identity", "prompt-card", "session-switch", "helper"]) {
  test(`${scenario}: authenticated native input and terminal-bound voice`, async () => {
    const turns: unknown[] = [];
    let cancelled = false;
    const finished = { pane: "p1", conversation: "orbit", status: "done" as const, finish_id: 7 };
    const fake = await startFakeOvis(scenario === "helper" ? { runtime: "hc", steps: [
      { at_ms: 0, roster: [{ ...finished, parent_pane_id: "missing" }] },
      { at_ms: 1, roster: [{ ...finished, finish_id: 8 }] },
      { at_ms: 2, roster: [{ ...finished, conversation: "replacement", finish_id: 9 }] },
    ] } : scenario.startsWith("speech-interrupt") || scenario === "upstream-no-speech" ? "session-switch" : scenario, {
      speech: scenario !== "upstream-no-speech",
      manualReceipt: scenario === "send-errors" || scenario === "speech-interrupt-pending",
      conversation: () => ({ source: "codex-transcript", history_id: "orbit", turns }),
      async speak() {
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
      async function waitFor(type: string) {
        await until(() => messages.some(m => m.type === type));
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
        send("terminal.key", { ...helperGrant, key: "", text: "Sky?", shift: false, speak: false, alt: false, ctrl: false });
        await until(() => fake.log.requests.some(r => r.includes("/api/pane/conversation")));
        await until(() => writes().length === 1);
        await Bun.sleep(25);
        send("terminal.key", { ...helperGrant, key: "Enter", text: "", shift: false, speak: true, alt: false, ctrl: false });
        await until(() => writes().length === 2);
        turns.push({ role: "user", ts: "1", parts: [{ kind: "text", text: "Sky?" }] },
          { role: "assistant", ts: "2", parts: [{ kind: "text", text: "Helper reply." }] });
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
      const key = (key: string, text = "", shift = false, speak = false) =>
        send("terminal.key", { ...grant, key, text, shift, speak, alt: false, ctrl: false });
      const begin = (clip_id: number) => send("voice.begin", { ...grant, clip_id });
      const refused = async (clip_id: number) => {
        clip(clip_id);
        expect(await waitFor("voice.end")).toMatchObject({ clip_id, error: expect.stringMatching(/.+/) });
      };
      if (scenario === "prompt-card") {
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
        key("Enter", "", false, true);
        await until(() => writes().length === 2);
        const enter = writes()[1]!;
        if (enter.type !== "input") throw Error("Not a key");
        fake.emit({ type: "input-result", pane_id: "p1", id: enter.id!, ok: false });
        expect(await waitFor("terminal.state")).toMatchObject({ ready: false });
        expect(writes()).toHaveLength(2);
        expect(fake.log.requests.some(r => r.startsWith("POST /api/speech"))).toBeFalse();
      } else if (scenario === "upstream-no-speech") {
        expect(row!.capabilities.speak).toBeFalse();
        key("", "Sky?");
        await until(() => writes().length === 1);
        await Bun.sleep(25);
        key("Enter", "", false, true);
        await until(() => writes().length === 2);
        turns.push({ role: "user", ts: "1", parts: [{ kind: "text", text: "Sky?" }] },
          { role: "assistant", ts: "2", parts: [{ kind: "text", text: "First. Second." }] });
        await Bun.sleep(300);
        expect(fake.log.requests.some(r => r.startsWith("POST /api/speech"))).toBeFalse();
        expect(messages.filter(f => f.type === "voice.reply.text" || f.type === "speech.chunk")).toBeEmpty();
        expect(JSON.stringify(messages)).not.toContain("Voice unavailable");
        expect(writes()).toHaveLength(2);
      } else {
        key("", "Sky?");
        await until(() => fake.log.requests.some(r => r.includes("/api/pane/conversation")));
        await until(() => writes().length === 1);
        const acknowledge = (i: number) => {
          const frame = writes()[i]!;
          if (frame.type !== "input") throw Error("Not a key");
          fake.emit({ type: "input-result", pane_id: "p1", id: frame.id!, ok: true });
        };
        const pending = scenario === "speech-interrupt-pending";
        if (pending) acknowledge(0);
        await Bun.sleep(25);
        key("Enter", "", false, true);
        await until(() => writes().length === 2);
        if (pending) {
          send("speech.stop", { agent_key });
          send("heartbeat", { id: "stopped" });
          await until(() => messages.some(m => m.id === "stopped"));
          acknowledge(1);
        }
        turns.push({ role: "user", ts: "1", parts: [{ kind: "text", text: "Sky?" }] },
          { role: "assistant", ts: "2", parts: [{ kind: "text", text: "First. Never requested." }] });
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
