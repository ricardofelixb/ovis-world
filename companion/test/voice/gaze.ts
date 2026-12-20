import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import { startFakeOvis } from "../fake-ovis";
import { speech, transcription } from "../fake-ovis/voice";

const prompt = "Chart the southern sky";
const answer = "Orion rises.\n\n- on\n- off";
const wav = fileURLToPath(new URL("desk.wav", import.meta.url));
const shots = process.env.GAZE_SHOTS;

async function run(mode: "audible" | "vanilla" | "muted-helper") {
  const root = await mkdtemp(`${tmpdir()}/gaze-voice-`);
  const vanilla = mode === "vanilla", helper = mode === "muted-helper";
  // Optional real-time regression: Godot's monotonic clock ignores time_scale.
  const replyDelay = mode === "audible" && process.env.GAZE_SLOW_REPLY === "1" ? 125000 : 220;
  const codex = { pane: "p1", conversation: "", ...(helper && { parent_pane_id: "other" }) };
  const other = { pane: "other", conversation: "other", status: "idle" as const };
  const screen = (text: string, question = prompt) => `› ${question}\n\n${text}\n\n› Ask anything\n\n  100% context left\n`;
  // An identical answer to another question isn't this take's baseline exchange.
  const final = "• Orion rises.\n\n  - on\n  - off";
  let visible = screen(final, "Store an old note");
  let tookMic = false;
  const spoken: unknown[] = [];
  const fake = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ ...codex, status: "idle", changed_at: 1 }, other] },
    { at_ms: 1, roster: [{ ...codex, status: "working", changed_at: 2 }, other] },
    { at_ms: 2, roster: [{ ...codex, status: "done", changed_at: 3, finish_id: 1 }, other] },
  ] }, {
    speech: !vanilla, visible: () => visible,
    async transcribe(request) {
      const audio = (await request.formData()).get("audio");
      const take = Buffer.from(audio instanceof Blob ? await audio.arrayBuffer() : new ArrayBuffer(0));
      tookMic = take.toString("ascii", 0, 4) === "RIFF" && take.length > 6400 && take.subarray(44).some(x => x !== 0);
      return tookMic ? transcription(prompt) : new Response(null, { status: 400 });
    },
    async speak(request) {
      spoken.push(await request.json());
      const pcm = Buffer.alloc(12000);
      for (let i = 0; i < pcm.length; i += 2) pcm.writeInt16LE(Math.round(5600 * Math.sin(i * Math.PI * 660 / 24000)), i);
      return speech(pcm);
    },
  });
  let working = false;
  let finish: ReturnType<typeof setTimeout> | undefined;
  const inject = setInterval(() => {
    if (working || !fake.log.frames.some(f => f.type === "submit" && f.pane_id === codex.pane)) return;
    working = true;
    visible = screen("• Working (1s • esc to interrupt)");
    fake.advance(1);
    finish = setTimeout(() => {
      visible = screen(final);
      fake.advance(1);
    }, replyDelay);
  }, 5);
  try {
    await Bun.write(`${root}/ovis-world/config.json`, JSON.stringify({ url: fake.url, transcribe_via: "vps" }));
    const rendered = shots && mode === "audible";
    const display = rendered ? ["--resolution", "1280x720"] : ["--headless"];
    const child = Bun.spawn(["tools/godot.sh", ...display,
      "--audio-driver", "Dummy", "--path", "game", "--script", "res://tests/interaction/gaze-voice.gd"], {
      env: { ...process.env, XDG_CONFIG_HOME: root, XDG_DATA_HOME: root, GAZE_MIC_WAV: wav,
        GAZE_MODE: mode, GAZE_SHOTS: rendered ? shots : "" }, stdout: "pipe", stderr: "pipe",
    });
    const timeout = setTimeout(() => child.kill(), replyDelay + (rendered ? 60000 : 18000));
    try {
      const [out, err, code] = await Promise.all([child.stdout.text(), child.stderr.text(), child.exited]);
      process.stdout.write(out);
      process.stderr.write(err);
      assert(!/^(?:SCRIPT |SHADER )?ERROR:|ObjectDB .*leaked at exit/m.test(out + err), "Godot logged an error");
      assert.equal(code, 0);
      assert.equal(fake.log.requests.filter(r => r === "POST /api/voice/transcribe").length, vanilla ? 0 : 1);
      const submits = fake.log.frames.filter(f => f.type === "submit");
      assert.equal(submits.length, vanilla ? 0 : 1);
      assert(fake.log.frames.filter(f => f.type === "attach").every(f => f.keep_size && f.pane_id === codex.pane));
      assert(!fake.log.frames.some(f => ["input", "resize", "keys", "insert"].includes(f.type)));
      if (!vanilla) {
        assert(tookMic);
        assert.deepEqual(submits.map(f => [f.text, f.pane_id, f.agent_only, f.expected_target]), [[prompt, codex.pane, true, undefined]]);
      }
      if (mode === "audible") {
        assert(out.includes("Voice mix with nonzero samples"));
        assert.equal(spoken.map(x => (x as { text: string }).text).join(""), answer);
        assert(spoken.every(x => (x as { voice: string }).voice === "george"));
      } else assert.deepEqual(spoken, []);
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
}

await run("audible");
await run("muted-helper");
await run("vanilla");
console.log("Gaze voice: one direct send per take, including a muted helper; no focus, terminal input, or vanilla send");
