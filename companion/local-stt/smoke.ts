// Opt-in test of the installed model. No microphone, audio files or transcript logs.
import { availableLocal, transcribeLocal } from "./index";

if (!availableLocal()) throw new Error("Run companion/local-stt/install.sh first");

function synthesize(voice: string, phrase: string) {
  const speech = Bun.spawnSync(["espeak-ng", "--stdout", "-v", voice, "-s", "145", phrase], {
    stderr: "ignore",
  });
  if (!speech.success) throw new Error("Speech synthesis failed");
  const converted = Bun.spawnSync([
    "ffmpeg", "-i", "pipe:0", "-bitexact", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", "-f", "wav", "pipe:1",
  ], { stdin: speech.stdout, stderr: "ignore" });
  const wav = converted.stdout;
  if (!converted.success || wav.toString("latin1", 36, 40) !== "data") throw new Error("WAV conversion failed");
  return wav;
}

async function check(label: string, wav: Buffer, expected: RegExp) {
  // A pipe isn't seekable, so finalize the two length placeholders in memory.
  wav.writeUInt32LE(wav.length - 8, 4);
  wav.writeUInt32LE(wav.length - 44, 40);
  const draft = await transcribeLocal(wav);
  if (!expected.test(draft)) throw new Error(`Recognition mismatch for ${label}`);
  console.log(`${label} synthetic speech passed`);
}

const first = synthesize("en-us", "Good morning. Please open the window and close the door.");
const spanish = synthesize("es", "Buenos dias. Hoy es un dia muy bonito para caminar por el parque.");
await check("en-us", first, /window.*door/i);
await check("es", spanish, /bonito.*caminar.*parque/i);

// Distinct phrases at the very start and end, across Whisper's 30-second windows.
const last = synthesize("en-us", "Thank you for your help. See you tomorrow morning.").subarray(44);
const minute = Buffer.alloc(44 + 60 * 32_000);
first.copy(minute);
last.copy(minute, minute.length - last.length);
await check("60s start and end", minute, /window.*door.*tomorrow.*morning/i);
