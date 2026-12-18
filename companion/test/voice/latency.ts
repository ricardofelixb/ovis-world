import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { startFakeOvis } from "../fake-ovis";
import { speech } from "../fake-ovis/voice";

const root = await mkdtemp(`${tmpdir()}/speech-`);
const samples: number[] = [], starts: number[] = [];
const turns: unknown[] = [];
const fake = await startFakeOvis("session-switch", {
  conversation: () => ({ source: "codex-rollout", history_id: "orbit", turns }),
  async speak() {
    const wav = Buffer.from(await speech().arrayBuffer());
    for (let i = 44; i < wav.length; i += 2) wav.writeInt16LE(Math.round(5600 * Math.sin(i * Math.PI * 660 / 24000)), i);
    return new Response(wav, { headers: { "content-type": "audio/wav" } });
  },
});
try {
  await Bun.write(`${root}/ovis-world/config.json`, JSON.stringify({ url: fake.url, transcribe_via: "off" }));
  const child = Bun.spawn(["tools/godot.sh", "--headless", "--audio-driver", "Dummy", "--path", "game", "--script",
    "res://tests/interaction/speech-trace.gd"], { env: { ...process.env, XDG_CONFIG_HOME: root, XDG_DATA_HOME: root }, stdout: "pipe" });
  const timeout = setTimeout(() => child.kill(), 20000);
  try {
    for await (const line of child.stdout.pipeThrough(new TextDecoderStream())) {
      for (const match of line.matchAll(/(inject|sample) (\d+)/g)) {
        if (match[1] === "inject") {
          const n = starts.length;
          assert.equal(fake.log.frames.filter(f => f.type === "submit").length, n + 1);
          turns.push({ role: "user", ts: String(2 * n), parts: [{ kind: "text", text: "Sky?" }] },
            { role: "assistant", ts: String(2 * n + 1), parts: [{ kind: "text", text: "Blue." }] });
          starts.push(Date.now());
        } else samples.push(Number(match[2]) - starts[samples.length]!);
      }
    }
    assert.equal(await child.exited, 0);
  } finally {
    clearTimeout(timeout);
    if (child.exitCode === null) child.kill();
    await child.exited;
  }
} finally {
  await fake.close();
  await rm(root, { recursive: true });
}
samples.sort((a, b) => a - b);
const p95 = samples[Math.ceil(samples.length * 0.95) - 1]!;
console.log(`Fake final sentence to nonzero Voice mix (Dummy): n=${samples.length} p95=${p95} ms`);
assert(samples.length === 20 && samples[0]! >= 0 && p95 < 400);
