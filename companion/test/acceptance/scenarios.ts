import assert from "node:assert/strict";
import { mkdir } from "node:fs/promises";
import { desktop, root } from "./desktop";
import { checkFrames, type Trace } from "./frames";
import { startFakeOvis } from "../fake-ovis";
import type { SessionSnapshot } from "../../src/ovis/protocol";
import { speech } from "../fake-ovis/voice";

const suite = ["observer", "night-shift", "blur", "interrupt", "speech-drop", "reconnect", "runtime-move", "session-switch", "unconfirmed-identity", "send-errors", "prompt-card"];
export const wav = `${root}/companion/test/voice/ready.wav`;
const turn = (role: string, text: string, ts: string) => ({ role, ts, parts: [{ kind: "text", text }] });

export async function scenario(name: string, canary = "", audit?: (dir: string) => Promise<void>) {
  const events: Trace[] = [];
  const night = ["night-shift", "interrupt", "speech-drop", "privacy"].includes(name);
  const fixture = night || name === "observer" ? "night-shift" : name === "blur" ? "session-switch" : name;
  const text = canary || "Chart the southern sky";
  const turns = [turn("user", "Sky?", "1"), turn("assistant", "Clear.", "2")];
  const pcm = Buffer.alloc(24000 * 2 * 5);
  for (let i = 0; i < pcm.length; i += 2) pcm.writeInt16LE(Math.round(4000 * Math.sin(i / 23)), i);
  let outage = 0, voiced = false, submitted = false, inserted = false;
  const offline = () => performance.now() < outage;
  const fake = await startFakeOvis(fixture, {
    offline, manualReceipt: name === "send-errors", transcript: text,
    conversation: () => ({ source: "pi-transcript", history_id: "orbit", turns, transcript_bytes: turns.length * 100 }),
    async speak(request) {
      voiced = (await request.text()).includes(text);
      return speech(pcm);
    },
    trace(socket, frame) {
      events.push({ socket, frame });
      if (frame.type === "input" && name === "send-errors") {
        fake.emit({ type: "input-result", id: frame.id!, pane_id: frame.pane_id, ok: false });
      } else if (frame.type === "input" && frame.text === "\r") {
        submitted = true;
        turns.push(turn("user", `WASDv\n${text}`, "3"), turn("assistant", `Reply ${text}.`, "4"));
      } else if (frame.type === "insert" || frame.type === "input") {
        if (frame.type === "insert") inserted = true;
        fake.emit({ type: "pty-data", pane_id: frame.pane_id, data: frame.text === "\x1b\r" ? "\r\n" : frame.text });
      }
    },
  });
  const out = `${root}/review/out/acceptance`;
  if (name === "night-shift") await mkdir(out, { recursive: true });
  const steps: string[] = [];
  const attachmentFrames = () => events.filter(({ frame }) =>
    ["attach", "detach", "role", "resize", "release-size"].includes(frame.type)).length;
  let beforeBlur = 0;
  try {
    await desktop(name, fake.url, 100000, line => {
      if (line.startsWith("TIMEOUT")) console.error(line);
      if (!line.startsWith("STEP ")) return;
      const step = line.slice(5);
      steps.push(step);
      console.log(name, step);
      if (step === "paint") {
        if (name === "reconnect") outage = performance.now() + 20000;
        if (name !== "blur") fake.advance(100);
        if (name === "session-switch") fake.advance(10);
        if (night) {
          fake.emit({ type: "pane-status", pane_id: "p1", agent_status: "idle" });
          const history = Array.from({ length: 40 }, (_, i) => `  ${String(i).padStart(2, "0")}    Meridian   /   Southern survey    ·    exposure verified\r\n`).join("");
          fake.emit({ type: "pty-data", pane_id: "p1", data: history + `\x1b[36mSurvey complete ${canary}\x1b[0m\r\n› ` });
        }
      }
      if (name === "blur" && step === "blurring") beforeBlur = attachmentFrames();
      if (name === "blur" && step === "blurred") {
        fake.emit({ type: "pty-data", pane_id: "p1", data: "\r\nOutput while away" });
      }
      if (name === "blur" && step === "typed") assert.equal(attachmentFrames(), beforeBlur);
      if (step === "revoked" && (name === "runtime-move" || name === "reconnect")) {
        assert.equal(fake.log.seen.length, 0);
        fake.advance(100);
      }
      if (step === "draft") assert(inserted && !submitted);
      if (step === "speaking") {
        if (name === "speech-drop") fake.drop(1012);
        else if (name !== "interrupt") fake.emit({ type: "pane-status", pane_id: "p1", agent_status: "working" });
      }
    }, [], { QA_WAV: wav, QA_TEXT: text, SYNTHETIC_SHOTS: name === "night-shift" && process.env.QA_PHOTOS === "1" ? out : "" }, audit);
    const writes = checkFrames(events, name !== "observer");
    assert.equal(fake.connections(), 0);
    const writesOutsideVoice = fake.log.requests.filter(route => route.startsWith("POST ") && !["POST /api/speech", "POST /api/voice/transcribe"].includes(route));
    // Only a fresh selection of the now-finished lead can share this receipt.
    assert.deepEqual(writesOutsideVoice, name === "reconnect" ? ["POST /api/seen"] : []);
    if (name === "reconnect") assert.deepEqual(fake.log.seen, [{ pc: "local", pane: "p1", epoch: "shift", id: 1, presented: "new" }]);
    if (night) {
      assert(voiced && submitted && inserted && steps.includes("draft") && steps.includes("speaking"));
      assert.deepEqual(writes.map(f => f.type === "input" ? f.text : f.type), [..."WASDv", "\x1b\r", "insert", "\r"]);
      if (name !== "speech-drop") assert(fake.log.frames.some(f => f.type === "detach" && f.pane_id === "p1"));
      if (steps.includes("working")) {
        const { snapshot } = await (await fetch(`${fake.url}/api/session/passive`)).json() as { snapshot: SessionSnapshot };
        assert.equal(snapshot.panes.find(p => p.pane_id === "p1")?.agent_status, "working");
      }
    } else if (name === "blur") {
      assert.deepEqual(writes.map(frame => frame.type === "input" ? frame.text : frame.type), ["w"]);
    } else {
      assert.equal(writes.length, name === "send-errors" ? 1 : 0);
      if (name === "prompt-card") fake.advance(100);
      if (name === "reconnect") assert(!offline() && steps.includes("recovered"));
    }
    console.log(`PASS ${name} writes=${writes.length} connections=0`);
  } finally {
    await fake.close();
  }
}

if (import.meta.main) {
  const selected = Bun.argv.slice(2);
  for (const name of selected.length ? selected : suite) {
    assert(suite.includes(name));
    await scenario(name);
  }
}
