import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { startFakeOvis } from "../fake-ovis";
import type { AgentRecord } from "../../src/model";

for (const scenario of ["speech-interrupt", "speech-interrupt-pending", "send-errors", "unconfirmed-identity", "prompt-card", "session-switch"]) {
  test(`${scenario}: authenticated companion, focused prompt and targeted submit log`, async () => {
    const turns: unknown[] = [];
    let cancelled = false;
    const fake = await startFakeOvis(scenario.startsWith("speech-interrupt") ? "session-switch" : scenario, {
      conversation: () => ({ source: "codex-rollout", history_id: "orbit", turns }),
      async speak(req) {
        const { speech } = await import("../fake-ovis/voice");
        const bytes = await speech().bytes();
        return new Response(new ReadableStream({
          start(controller) { controller.enqueue(bytes.slice(0, 23)); controller.enqueue(bytes.slice(23)); },
          cancel() { cancelled = true; },
        }));
      },
    });
    const dir = await mkdtemp(`${tmpdir()}/world-send-`);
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
        for (let i = 0; i < 300; i++) {
          const frame = messages.find(m => m.type === type);
          if (frame) { messages.splice(messages.indexOf(frame), 1); return frame; }
          await Bun.sleep(5);
        }
        throw Error(`Missing ${type}`);
      }
      await waitFor("welcome");
      for (let i = 0; i < 200 && !row; i++) await Bun.sleep(5);
      if (!row) throw Error("No roster");
      const agent = row;
      const submit = () => fake.log.frames.filter(f => f.type === "submit");
      if (scenario === "prompt-card") fake.advance(100);
      send("focus.set", { agent_key: agent.key });
      const card = await waitFor("card.state");
      expect(card.agent_key).toBe(agent.key);
      if (scenario === "unconfirmed-identity") {
        expect(agent).toMatchObject({ label: "Terminal", target: null, capabilities: { send: false } });
        expect(card.reason).toBe("Conversation not confirmed");
      } else if (scenario === "prompt-card") {
        expect(card).toMatchObject({ question: "Which constellation should we chart?", options: ["Orion"], reason: "Answer in Ovis" });
      } else {
        expect(card.reason).toBe("");
        const audio = await Bun.file(import.meta.dir + "/../voice/ready.wav").bytes();
        const packet = Buffer.alloc(16 + audio.length);
        packet.writeUInt32LE(1); packet.writeUInt32LE(9, 4); packet.writeUInt32LE(1, 12); packet.set(audio, 16);
        ws.send(packet);
        expect(await waitFor("voice.end")).toMatchObject({ clip_id: 9, error: "" });
        expect(messages.some(m => m.final === "Chart the southern sky")).toBeTrue();
      }
      expect(submit()).toBeEmpty();
      const confirm = (confirm_id: string) => send("send.confirmed", { agent_key: agent.key, target_binding: agent.target?.binding ?? "invalid", text: "Chart the southern sky", confirm_id });
      if (scenario.startsWith("speech-interrupt")) {
        send("send.confirmed", { agent_key: agent.key, target_binding: agent.target!.binding, text: "Sky?", confirm_id: "ask", speak: true });
        const pending = scenario.endsWith("pending");
        if (pending) send("speech.stop", { agent_key: agent.key });
        expect(await waitFor("action.result")).toMatchObject({ outcome: "sent" });
        turns.push({ role: "user", ts: "1", parts: [{ kind: "text", text: "Sky?" }] },
          { role: "assistant", ts: "2", parts: [{ kind: "text", text: "First. Never requested." }] });
        if (pending) {
          await Bun.sleep(350);
          expect(submit()).toHaveLength(1);
          expect(fake.log.requests.filter(r => r.includes("/api/speech"))).toBeEmpty();
          send("bye");
          expect(await child.exited).toBe(0);
          return;
        }
        expect(await waitFor("voice.reply.text")).toMatchObject({ confirm_id: "ask", text: "First." });
        await waitFor("speech.chunk");
        const after = fake.log.frames.length;
        send("speech.stop", { agent_key: agent.key });
        for (let i = 0; !cancelled && i < 100; i++) await Bun.sleep(10);
        expect(cancelled).toBeTrue();
        expect(fake.log.requests.filter(r => r.includes("/api/speech"))).toHaveLength(1);
        expect(submit()).toHaveLength(1);
        expect(fake.log.frames.slice(after).filter(f => /keys|input|interrupt|submit|send/.test(f.type))).toBeEmpty();
        expect(messages.filter(f => f.type === "voice.reply.text")).toBeEmpty();
        send("bye");
        expect(await child.exited).toBe(0);
        return;
      }
      const outcomes = scenario === "send-errors" ? ["withdrawn", "withdrawn", "unknown", "unknown"] : scenario === "session-switch" ? ["sent", "withdrawn"] : ["withdrawn"];
      let attempts = 0;
      for (const [index, outcome] of outcomes.entries()) {
        if (index) fake.advance(100);
        if (index === 3) fake.dropSubmit();
        const start = performance.now();
        confirm(String(index)); confirm(String(index));
        const result = await waitFor("action.result");
        expect(result).toMatchObject({ outcome, confirm_id: String(index) });
        if (outcome === "unknown") expect(result.message).toBe("Outcome unknown, look at the terminal");
        expect(performance.now() - start).toBeLessThan(300);
        if (scenario === "send-errors" || outcome === "sent") attempts++;
        expect(submit()).toHaveLength(attempts);
        for (const frame of submit()) expect(frame.expected_target).toBe(agent.target!.binding);
      }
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
