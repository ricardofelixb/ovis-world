import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import { speechChunks, speechText } from "../../src/voice/speech";
import { speech } from "../fake-ovis/voice";
import { fakeEngine, type SpeechRequest } from "./fake-engine";
import { voiceHc } from "./hc-fixture";

const prompt = "Chart the southern sky";
const answer = "Orion rises.\n\nThe next line is private.\nghp_fake_secret";
const wav = fileURLToPath(new URL("desk.wav", import.meta.url));
const shots = process.env.GAZE_SHOTS;

async function run(mode: "audible" | "no-engine" | "muted-helper", harness: "agy" | "pi" | "codex") {
  const root = await mkdtemp(`${tmpdir()}/gaze-voice-`);
  const silent = mode === "no-engine";
  const spoken: SpeechRequest[] = [];
  try {
    const fake = await voiceHc(root, { prompt, answer, harness, helper: mode === "muted-helper" });
    try {
      await using _engine = silent ? undefined : await fakeEngine(root, request => {
        spoken.push(request);
        const pcm = Buffer.alloc(12000);
        for (let i = 0; i < pcm.length; i += 2) pcm.writeInt16LE(Math.round(5600 * Math.sin(i * Math.PI * 660 / 24000)), i);
        return speech(pcm);
      });
      if (harness === "codex") {
        await Bun.write(`${root}/godot/app_userdata/Ovis World/settings.cfg`, "[comfort]\nspeak_replies=false\nvoice=95\n");
      }
      const rendered = shots && mode === "audible" && `${shots}/${harness}`;
      if (rendered) await mkdir(rendered, { recursive: true });
      const godot = rendered ? ["tools/render-godot.sh", "--resolution", "1280x720"] : ["tools/godot.sh", "--headless"];
      const child = Bun.spawn([...godot,
        "--audio-driver", "Dummy", "--path", "game", "--script", "res://tests/interaction/gaze-voice.gd"], {
        env: { ...process.env, ...fake.env, ...(rendered && process.platform === "linux" && { OVIS_DISPLAY_DRIVER: "wayland" }), GAZE_MIC_WAV: wav,
          GAZE_MODE: mode, GAZE_AGENT: harness, GAZE_SHOTS: rendered || "" }, stdout: "pipe", stderr: "pipe",
      });
      const timeout = setTimeout(() => child.kill(), rendered ? 60000 : 18000);
      try {
        const [out, err, code] = await Promise.all([child.stdout.text(), child.stderr.text(), child.exited]);
        process.stdout.write(out);
        process.stderr.write(err);
        assert(!/^(?:SCRIPT |SHADER )?ERROR:|ObjectDB .*leaked at exit/m.test(out + err), "Godot logged an error");
        assert.equal(code, 0);
        assert.equal(await fake.transcribed(), !silent);
        assert.deepEqual(fake.sent, silent ? [] : [{ terminal: "p1", text: prompt }]);
        assert(fake.calls.every(call => call.method !== "terminal.attach"));
        assert(!fake.controls.some(frame => frame.kind === 0 || frame.kind === 3));
        if (mode === "audible") {
          assert(out.includes("Voice mix with nonzero samples"));
          assert.deepEqual(spoken.map(x => x.text), speechChunks(speechText("Orion rises.\n\nThe next line is private.")));
          assert(spoken.every(x => x.voice === "george"));
        } else assert.deepEqual(spoken, []);
      } finally {
        clearTimeout(timeout);
        if (child.exitCode === null) child.kill();
        await child.exited;
      }
    } finally { await fake.close(); }
  } finally { await rm(root, { recursive: true }); }
}

await run("audible", "agy");
await run("audible", "codex");
await run("muted-helper", "pi");
await run("no-engine", "agy");
console.log("Gaze voice: one hc send per take, including a muted helper; no focus, terminal input, or send without an engine");
