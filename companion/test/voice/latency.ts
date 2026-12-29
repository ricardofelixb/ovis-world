import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { speech } from "../voice/fake-engine";
import { fakeEngine, type SpeechRequest } from "./fake-engine";
import { voiceHc } from "./hc-fixture";

const root = await mkdtemp(`${tmpdir()}/speech-`);
const samples: number[] = [], starts: number[] = [], previews: SpeechRequest[] = [];
try {
  const fake = await voiceHc(root, { prompt: "Sky?", answer: "Blue.", onFinish: () => starts.push(Date.now()) });
  try {
    await using _engine = await fakeEngine(root, request => {
      if (request.voice !== "george") previews.push(request);
      const pcm = Buffer.alloc(480);
      for (let i = 0; i < pcm.length; i += 2) pcm.writeInt16LE(Math.round(5600 * Math.sin((i + 44) * Math.PI * 660 / 24000)), i);
      return speech(pcm);
    });
    const child = Bun.spawn(["tools/godot.sh", "--headless", "--audio-driver", "Dummy", "--path", "game", "--script",
      "res://tests/interaction/speech-trace.gd"], { env: { ...process.env, ...fake.env, QA_WAV: `${import.meta.dir}/ready.wav` }, stdout: "pipe" });
    const timeout = setTimeout(() => child.kill(), 20000);
    try {
      const lines = (async () => {
        for await (const chunk of child.stdout.pipeThrough(new TextDecoderStream())) {
          for (const match of chunk.matchAll(/sample (\d+)/g)) samples.push(Number(match[1]) - starts[samples.length]!);
          for (const measurement of chunk.matchAll(/^Preview peak .+$/gm)) console.log(measurement[0]);
        }
      })();
      const [code] = await Promise.all([child.exited, lines]);
      assert.equal(code, 0);
      assert.equal(starts.length, 20);
      assert.equal(fake.sent.length, 20);
      assert.equal(fake.calls.filter(call => call.method === "terminal.read").length, 20);
      assert.deepEqual(previews, Array.from({ length: 2 }, () => ({ text: "Here is how I sound.", voice: "vera" as const })));
      assert(fake.calls.every(call => call.method !== "terminal.attach"));
      assert(!fake.controls.some(frame => frame.kind === 0 || frame.kind === 3));
    } finally {
      clearTimeout(timeout);
      if (child.exitCode === null) child.kill();
      await child.exited;
    }
  } finally { await fake.close(); }
} finally { await rm(root, { recursive: true }); }
samples.sort((a, b) => a - b);
const p95 = samples[Math.ceil(samples.length * 0.95) - 1]!;
console.log(`Fake hc turn to nonzero Voice mix (Dummy): n=${samples.length} p95=${p95} ms`);
assert(samples.length === 20 && samples[0]! >= 0 && p95 < 400);
