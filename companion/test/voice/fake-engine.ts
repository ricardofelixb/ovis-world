import { mkdir } from "node:fs/promises";
import { dirname, join } from "node:path";
import type { SpeechEngine } from "../../src/voice/engine";
import { dataDirectory } from "../../src/platform/config";
import { engineBinary, voiceRelease } from "../../src/voice/install";
import type { SpeechVoice } from "../../src/voice/speech";
import { testProfile } from "../profile";

export type SpeechRequest = { text: string; voice: SpeechVoice };
export type Speak = (request: SpeechRequest, signal: AbortSignal) => Response | Promise<Response>;

// Installs a stand-in for `pocket-tts serve` in a test's profile. It passes each request to `speak` in this process.
// `starts` holds the engine PIDs with what each was started with.
export async function fakeEngine(root: string, speak: Speak = () => speech(), { startMs = 0, ready = true } = {}) {
  const starts: { pid: number; args: string[]; env: Record<string, string> }[] = [];
  const server = Bun.serve({ hostname: "127.0.0.1", port: 0, idleTimeout: 0, async fetch(request) {
    if (new URL(request.url).pathname === "/start") {
      starts.push(await request.json() as typeof starts[number]);
      return new Response();
    }
    const form = new URLSearchParams(await request.text());
    return speak({ text: form.get("text")!, voice: form.get("voice_url") as SpeechVoice }, request.signal);
  } });
  const dir = join(dataDirectory(testProfile(root)), "voice");
  const binary = engineBinary(dir, voiceRelease()!);
  async function install() {
    await mkdir(dirname(binary), { recursive: true });
    await Bun.write(binary, `#!${process.execPath}
      const { pid, env } = process;
      await fetch("${server.url}start", { method: "POST", body: JSON.stringify({ pid, env, args: Bun.argv.slice(2) }) });
      const server = Bun.serve({ hostname: "127.0.0.1", port: 0, idleTimeout: 0, fetch: async request =>
        fetch("${server.url}tts", { method: "POST", body: await request.text(), signal: request.signal }) });
      await Bun.sleep(${startMs});
      console.error("INFO: Loading model");
      if (${ready}) console.error("INFO: Server running on http://127.0.0.1:" + server.port + " (Press CTRL+C to quit)");
    `);
    await Bun.$`chmod +x ${binary}`;
  }
  await install();
  return { dir, binary, starts, install, async [Symbol.asyncDispose]() {
    for (const { pid } of starts) try { process.kill(pid, "SIGKILL"); } catch { /* already gone */ }
    await server.stop(true);
  } };
}

// The engine without its process, for tests of what is spoken and when.
export function stubEngine(speak: Speak = () => speech(), installed = () => true) {
  const wakeVoices: (SpeechVoice | undefined)[] = [];
  const engine = { installed, wakes: 0, wakeVoices, wake(voice?: SpeechVoice) { engine.wakes++; wakeVoices.push(voice); }, async *speak(text: string, voice: SpeechVoice, signal: AbortSignal) {
    if (!installed()) throw Error("No voice engine installed");
    const response = await speak({ text, voice }, signal);
    if (!response.ok || !response.body) throw Error("engine failed");
    yield* response.body;
  } } satisfies SpeechEngine & { wakes: number; wakeVoices: (SpeechVoice | undefined)[] };
  return engine;
}

// A Pocket TTS WAV response: 10 ms mono PCM silence at 24 kHz.
export function speech(pcm: Buffer = Buffer.alloc(480)) {
  const wav = Buffer.alloc(44 + pcm.length);
  pcm.copy(wav, 44);
  wav.write("RIFF");
  wav.writeUInt32LE(wav.length - 8, 4);
  wav.write("WAVEfmt ", 8);
  wav.writeUInt32LE(16, 16);
  wav.writeUInt16LE(1, 20);
  wav.writeUInt16LE(1, 22);
  wav.writeUInt32LE(24000, 24);
  wav.writeUInt32LE(48000, 28);
  wav.writeUInt16LE(2, 32);
  wav.writeUInt16LE(16, 34);
  wav.write("data", 36);
  wav.writeUInt32LE(wav.length - 44, 40);
  return new Response(wav, { headers: { "content-type": "audio/wav" } });
}

export async function running(pid: number) {
  const stat = await Bun.file(`/proc/${pid}/stat`).text().catch(() => "");
  return stat !== "" && !stat.includes(") Z ");
}

export async function until(done: () => unknown, ms = 5000) {
  for (const end = performance.now() + ms; !await done();) {
    if (performance.now() > end) throw Error(`Timed out: ${done}`);
    await Bun.sleep(5);
  }
}
