import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import { speechChunks, speechText } from "../../src/voice/speech";
import { startFakeOvis } from "../fake-ovis";
import { speech, transcription } from "../fake-ovis/voice";
import { testProfile } from "../profile";
import { fakeEngine, type SpeechRequest } from "./fake-engine";

const prompt = "Chart the southern sky";
const answer = "Orion rises.\n\n• on/off\n• Password: synthetic\n\n> Worked for 3s\n\n```\n    Worked for 3s\n```";
const wav = fileURLToPath(new URL("desk.wav", import.meta.url));
const shots = process.env.GAZE_SHOTS;

async function run(mode: "audible" | "no-engine" | "muted-helper", harness: "agy" | "pi" | "codex") {
  const root = await mkdtemp(`${tmpdir()}/gaze-voice-`);
  const silent = mode === "no-engine", helper = mode === "muted-helper";
  // Optional real-time regression: Godot's monotonic clock ignores time_scale.
  const delayReply = mode === "audible" && harness === "agy" && process.env.GAZE_SLOW_REPLY === "1";
  const replyDelay = delayReply ? 125000 : 220;
  const desk = { pane: "p1", conversation: "", agent: harness, ...(helper && { parent_pane_id: "other" }) };
  const other = { pane: "other", conversation: "other", status: "idle" as const };
  const screen = (text: string, question = prompt) => `› ${question}\n\n${text}\n\n› Ask anything\n\n  100% context left\n`;
  // An identical answer to another question isn't this take's baseline exchange.
  const final = `• ${answer.replaceAll("\n", "\n  ")}`;
  let visible = screen(final, "Store an old note");
  let promptTime = "", answerTime = "";
  let tookMic = false;
  const spoken: SpeechRequest[] = [];
  const fake = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ ...desk, status: "idle", changed_at: 1 }, other] },
    { at_ms: 1, roster: [{ ...desk, status: "working", changed_at: 2 }, other] },
    { at_ms: 2, roster: [{ ...desk, status: "done", changed_at: 3, finish_id: 1 }, other] },
  ] }, {
    refusals: harness === "codex" ? { p1: { code: "codex_target_off", message: "No bound Codex target" } } : undefined,
    visible: () => visible,
    conversation: () => harness === "codex" ? { source: "scrollback", turns: [], unavailable: "no_reader" }
      : { source: `${harness}-transcript`, history_id: answerTime ? "orbit" : "unwritten:orbit",
          server_time: new Date().toISOString(), turns: answerTime ? [
            { role: "user", ts: promptTime, parts: [{ kind: "text", text: prompt }] },
            { role: "assistant", ts: answerTime, parts: [{ kind: "text", text: answer }] },
          ] : [] },
    async transcribe(request) {
      const audio = (await request.formData()).get("audio");
      const take = Buffer.from(audio instanceof Blob ? await audio.arrayBuffer() : new ArrayBuffer(0));
      tookMic = take.toString("ascii", 0, 4) === "RIFF" && take.length > 6400 && take.subarray(44).some(x => x !== 0);
      return tookMic ? transcription(prompt) : new Response(null, { status: 400 });
    },
  });
  await using _engine = silent ? undefined : await fakeEngine(root, request => {
    spoken.push(request);
    const pcm = Buffer.alloc(12000);
    for (let i = 0; i < pcm.length; i += 2) pcm.writeInt16LE(Math.round(5600 * Math.sin(i * Math.PI * 660 / 24000)), i);
    return speech(pcm);
  });
  let working = false;
  let finish: ReturnType<typeof setTimeout> | undefined;
  const inject = setInterval(() => {
    if (working || !fake.log.frames.some(f => f.type === "submit" && f.pane_id === desk.pane)) return;
    working = true;
    promptTime = new Date().toISOString();
    visible = screen("• Working (1s • esc to interrupt)");
    fake.advance(1);
    finish = setTimeout(() => {
      answerTime = new Date().toISOString();
      visible = screen(`▸ Worked for 2s\n\n${final}\n\n  Worked for 1h 3m 4s • Oct 29, 2025 at 7:05 PM   \n\n`).replaceAll("\n", "\r\n");
      fake.advance(1);
    }, replyDelay);
  }, 5);
  try {
    await Bun.write(`${root}/ovis-world/config.json`, JSON.stringify({ url: fake.url, transcribe_via: "vps" }));
    if (harness === "codex") {
      await Bun.write(`${root}/godot/app_userdata/Ovis World/settings.cfg`, "[comfort]\nspeak_replies=false\nvoice=95\n");
    }
    const rendered = shots && mode === "audible" && `${shots}/${harness}`;
    if (rendered) await mkdir(rendered, { recursive: true });
    const godot = rendered ? ["tools/render-godot.sh", "--resolution", "1280x720"] : ["tools/godot.sh", "--headless"];
    const child = Bun.spawn([...godot,
      "--audio-driver", "Dummy", "--path", "game", "--script", "res://tests/interaction/gaze-voice.gd"], {
      env: { ...process.env, ...testProfile(root), GAZE_MIC_WAV: wav,
        GAZE_MODE: mode, GAZE_AGENT: harness, GAZE_SHOTS: rendered || "", GAZE_SLOW_REPLY: delayReply ? "1" : "" }, stdout: "pipe", stderr: "pipe",
    });
    const timeout = setTimeout(() => child.kill(), replyDelay + (rendered ? 60000 : 18000));
    try {
      const [out, err, code] = await Promise.all([child.stdout.text(), child.stderr.text(), child.exited]);
      process.stdout.write(out);
      process.stderr.write(err);
      assert(!/^(?:SCRIPT |SHADER )?ERROR:|ObjectDB .*leaked at exit/m.test(out + err), "Godot logged an error");
      assert.equal(code, 0);
      assert.equal(fake.log.requests.filter(r => r === "POST /api/voice/transcribe").length, silent ? 0 : 1);
      const submits = fake.log.frames.filter(f => f.type === "submit");
      assert.equal(submits.length, silent ? 0 : 1);
      assert(fake.log.frames.filter(f => f.type === "attach").every(f => f.keep_size && f.pane_id === desk.pane));
      assert(!fake.log.frames.some(f => ["take-over", "input", "resize", "keys", "insert"].includes(f.type)));
      if (harness !== "codex") assert(!fake.log.requests.some(r => r.startsWith("GET /api/pane/read")));
      if (!silent) {
        assert(tookMic);
        assert.deepEqual(submits.map(f => [f.text, f.pane_id, f.agent_only, f.expected_target]), [[prompt, desk.pane, true, undefined]]);
      }
      if (mode === "audible") {
        assert(out.includes("Voice mix with nonzero samples"));
        assert.deepEqual(spoken.map(x => x.text), speechChunks(speechText(answer)));
        assert(spoken.every(x => x.voice === "george"));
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

await run("audible", "agy");
await run("audible", "codex");
await run("muted-helper", "pi");
await run("no-engine", "agy");
console.log("Gaze voice: one direct send per take, including a muted helper; no focus, terminal input, or send without an engine");
