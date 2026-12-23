import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { startFakeOvis } from "../fake-ovis";
import { speech } from "../fake-ovis/voice";
import { testProfile } from "../profile";
import { fakeEngine, type SpeechRequest } from "./fake-engine";

const root = await mkdtemp(`${tmpdir()}/speech-`);
const samples: number[] = [], starts: number[] = [];
const turns: unknown[] = [], previews: SpeechRequest[] = [];
const roster = { pane: "p1", conversation: "orbit" };
const fake = await startFakeOvis({ runtime: "hc", steps: [
  { at_ms: 0, roster: [{ ...roster, status: "idle" }] },
  ...Array.from({ length: 20 }, (_, n) => [
    { at_ms: 2 * n + 1, roster: [{ ...roster, status: "working" as const }] },
    { at_ms: 2 * n + 2, roster: [{ ...roster, status: "done" as const, finish_id: n + 1 }] },
  ]).flat(),
] }, {
  transcript: "Sky?",
  conversation: () => ({ source: "codex-transcript", history_id: "orbit", turns }),
});
const engine = await fakeEngine(root, request => {
  if (request.voice !== "george") previews.push(request);
  const pcm = Buffer.alloc(480);
  for (let i = 0; i < pcm.length; i += 2) pcm.writeInt16LE(Math.round(5600 * Math.sin((i + 44) * Math.PI * 660 / 24000)), i);
  return speech(pcm);
});
// Simulate one response per roaming take.
let working = false;
let finish: ReturnType<typeof setTimeout> | undefined;
const inject = setInterval(() => {
  if (working) return;
  const n = starts.length;
  if (!fake.log.frames.filter(f => f.type === "submit" && f.text === "Sky?")[n]) return;
  working = true;
  turns.push({ role: "user", ts: String(2 * n), parts: [{ kind: "text", text: "Sky?" }] });
  fake.advance(1);
  finish = setTimeout(() => {
    turns.push({ role: "assistant", ts: String(2 * n + 1), parts: [{ kind: "text", text: "Blue." }] });
    starts.push(Date.now());
    fake.advance(1);
    working = false;
  }, 220);
}, 5);
try {
  await Bun.write(`${root}/ovis-world/config.json`, JSON.stringify({ url: fake.url, transcribe_via: "vps" }));
  const child = Bun.spawn(["tools/godot.sh", "--headless", "--audio-driver", "Dummy", "--path", "game", "--script",
    "res://tests/interaction/speech-trace.gd"], { env: { ...process.env, QA_WAV: `${import.meta.dir}/ready.wav`, ...testProfile(root) }, stdout: "pipe" });
  const timeout = setTimeout(() => child.kill(), 20000);
  try {
    for await (const line of child.stdout.pipeThrough(new TextDecoderStream())) {
      for (const match of line.matchAll(/sample (\d+)/g)) samples.push(Number(match[1]) - starts[samples.length]!);
      for (const measurement of line.matchAll(/^Preview peak .+$/gm)) console.log(measurement[0]);
    }
    assert.equal(await child.exited, 0);
    assert.equal(starts.length, 20);
    assert.deepEqual(previews, Array.from({ length: 2 }, () => ({ text: "Here is how I sound.", voice: "vera" as const })));
    assert(!fake.log.frames.some(f => f.type === "input"));
  } finally {
    clearTimeout(timeout);
    if (child.exitCode === null) child.kill();
    await child.exited;
  }
} finally {
  clearInterval(inject);
  clearTimeout(finish);
  await engine[Symbol.asyncDispose]();
  await fake.close();
  await rm(root, { recursive: true });
}
samples.sort((a, b) => a - b);
const p95 = samples[Math.ceil(samples.length * 0.95) - 1]!;
console.log(`Fake final sentence to nonzero Voice mix (Dummy): n=${samples.length} p95=${p95} ms`);
assert(samples.length === 20 && samples[0]! >= 0 && p95 < 400);
