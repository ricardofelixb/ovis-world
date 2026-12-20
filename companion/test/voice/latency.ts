import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { startFakeOvis } from "../fake-ovis";
import { speech } from "../fake-ovis/voice";

const root = await mkdtemp(`${tmpdir()}/speech-`);
const samples: number[] = [], starts: number[] = [];
const turns: unknown[] = [], previews: unknown[] = [];
const roster = { pane: "p1", conversation: "orbit" };
const fake = await startFakeOvis({ runtime: "hc", steps: [
  { at_ms: 0, roster: [{ ...roster, status: "idle" }] },
  ...Array.from({ length: 20 }, (_, n) => [
    { at_ms: 2 * n + 1, roster: [{ ...roster, status: "working" as const }] },
    { at_ms: 2 * n + 2, roster: [{ ...roster, status: "done" as const, finish_id: n + 1 }] },
  ]).flat(),
] }, {
  conversation: () => ({ source: "codex-transcript", history_id: "orbit", turns }),
  async speak(request) {
    const body = await request.json();
    if (body && typeof body === "object" && "voice" in body && body.voice !== "george") previews.push(body);
    const wav = Buffer.from(await speech().arrayBuffer());
    for (let i = 44; i < wav.length; i += 2) wav.writeInt16LE(Math.round(5600 * Math.sin(i * Math.PI * 660 / 24000)), i);
    return new Response(wav, { headers: { "content-type": "audio/wav" } });
  },
});
// Native Enter drives only the simulated agent, not the speech channel.
let working = false;
let finish: ReturnType<typeof setTimeout> | undefined;
const inject = setInterval(() => {
  if (working) return;
  const n = starts.length;
  const enter = fake.log.frames.filter(f => f.type === "input" && f.text === "\r")[n];
  if (enter?.type !== "input" || !fake.log.sent.some(f => f.type === "input-result" && f.id === enter.id && f.ok)) return;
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
  await Bun.write(`${root}/ovis-world/config.json`, JSON.stringify({ url: fake.url, transcribe_via: "off" }));
  const child = Bun.spawn(["tools/godot.sh", "--headless", "--audio-driver", "Dummy", "--path", "game", "--script",
    "res://tests/interaction/speech-trace.gd"], { env: { ...process.env, XDG_CONFIG_HOME: root, XDG_DATA_HOME: root }, stdout: "pipe" });
  const timeout = setTimeout(() => child.kill(), 20000);
  try {
    for await (const line of child.stdout.pipeThrough(new TextDecoderStream())) {
      for (const match of line.matchAll(/sample (\d+)/g)) samples.push(Number(match[1]) - starts[samples.length]!);
      for (const measurement of line.matchAll(/^Preview peak .+$/gm)) console.log(measurement[0]);
    }
    assert.equal(await child.exited, 0);
    assert.equal(starts.length, 20);
    assert.deepEqual(previews, Array.from({ length: 2 }, () => ({ voice: "vera", text: "Here is how I sound." })));
    assert(!fake.log.frames.some(f => f.type === "submit"));
  } finally {
    clearTimeout(timeout);
    if (child.exitCode === null) child.kill();
    await child.exited;
  }
} finally {
  clearInterval(inject);
  clearTimeout(finish);
  await fake.close();
  await rm(root, { recursive: true });
}
samples.sort((a, b) => a - b);
const p95 = samples[Math.ceil(samples.length * 0.95) - 1]!;
console.log(`Fake final sentence to nonzero Voice mix (Dummy): n=${samples.length} p95=${p95} ms`);
assert(samples.length === 20 && samples[0]! >= 0 && p95 < 400);
