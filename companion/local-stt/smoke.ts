// Opt-in test of the installed model. No microphone, audio files or transcript logs.
import { availableLocal, transcribeLocal } from "./index";

if (!availableLocal()) throw new Error("Run companion/local-stt/install.sh first");

async function check(voice: string, phrase: string, expected: RegExp) {
  const speech = Bun.spawnSync(["espeak-ng", "--stdout", "-v", voice, "-s", "145", phrase], {
    stderr: "ignore",
  });
  if (!speech.success) throw new Error("Speech synthesis failed");
  const converted = Bun.spawnSync([
    "ffmpeg", "-i", "pipe:0", "-bitexact", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", "-f", "wav", "pipe:1",
  ], { stdin: speech.stdout, stderr: "ignore" });
  const wav = converted.stdout;
  if (!converted.success || wav.toString("latin1", 36, 40) !== "data") throw new Error("WAV conversion failed");
  // A pipe isn't seekable, so finalize the two length placeholders in memory.
  wav.writeUInt32LE(wav.length - 8, 4);
  wav.writeUInt32LE(wav.length - 44, 40);
  const draft = await transcribeLocal(wav);
  if (!expected.test(draft)) throw new Error(`Recognition mismatch for ${voice}`);
  console.log(`${voice} synthetic speech passed`);
}

await check("en-us", "Good morning. Please open the window and close the door.", /window.*door/i);
await check("es", "Buenos dias. Hoy es un dia muy bonito para caminar por el parque.", /bonito.*caminar.*parque/i);
