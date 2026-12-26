import { existsSync, rmSync, writeFileSync } from "node:fs";
import { readdir, readFile, rm } from "node:fs/promises";
import { Agent, request, type IncomingMessage } from "node:http";
import { dirname, join } from "node:path";
import { commandLine, systemEnvironment, tiedToParent } from "../platform/voice";
import { engineBinary, LANGUAGE, voiceDirectory, voiceRelease } from "./install";
import { SPEECH_DEFAULT_VOICE, type SpeechVoice } from "./speech";

// Settles with `work`, or as soon as the listener interrupts.
const until = <T>(work: Promise<T>, signal: AbortSignal) => new Promise<T>((resolve, reject) => {
  signal.throwIfAborted();
  signal.addEventListener("abort", () => reject(signal.reason), { once: true });
  work.then(resolve, reject);
});

// fetch would send this through the player's HTTP proxy, which can't reach this PC's loopback.
const post = (url: string, form: Record<string, string>, signal: AbortSignal, agent?: Agent) => new Promise<IncomingMessage>((resolve, reject) => {
  request(url, { method: "POST", signal, agent, headers: { "content-type": "application/x-www-form-urlencoded" } }, resolve)
    .on("error", reject).end(String(new URLSearchParams(form)));
});

// The address the engine logs once it listens, or undefined if it exits first. An unread log would stall it.
function listening(log: ReadableStream<Uint8Array>) {
  const { promise, resolve } = Promise.withResolvers<string | undefined>();
  void (async () => {
    const decoder = new TextDecoder();
    let text: string | undefined = "";
    for await (const bytes of log) {
      if (text === undefined) continue;
      text += decoder.decode(bytes, { stream: true });
      const url = /running on (http:\/\/127\.0\.0\.1:\d+)\s/.exec(text)?.[1];
      if (!url) continue;
      resolve(url);
      text = undefined;
    }
  })().catch(() => {}).finally(() => resolve(undefined));
  return promise;
}

function alive(pid: number) {
  try {
    return pid > 0 && process.kill(pid, 0);
  } catch (error) {
    return (error as NodeJS.ErrnoException).code === "EPERM";
  }
}

export type SpeechEngine = Pick<ReturnType<typeof speechEngine>, "installed" | "wake" | "speak">;

// Runs `pocket-tts serve` while speech is in use, so the model loads once. Requests take turns.
export function speechEngine({ dir = voiceDirectory(), idleMs = 10 * 60_000, startMs = 60_000 } = {}) {
  const release = voiceRelease();
  const binary = release && engineBinary(dir, release);
  let child: Bun.Subprocess | undefined;
  let running: Promise<{ url: string; agent: Agent }> | undefined;
  let httpAgent: Agent | undefined;
  let queue: Promise<unknown> = Promise.resolve();
  let active = 0;
  let idle: ReturnType<typeof setTimeout> | undefined;

  const installed = () => !!binary && existsSync(binary);

  async function start(voice: SpeechVoice = SPEECH_DEFAULT_VOICE) {
    if (!binary || !installed()) throw Error("No voice engine installed");
    const agent = httpAgent = new Agent({ keepAlive: true, maxSockets: 2 });
    // The model cache is complete, so the engine needs no network. A real address would cost seconds of retries.
    const own = child = Bun.spawn(tiedToParent([binary, "serve", "--host", "127.0.0.1", "--port", "0",
      "--language", LANGUAGE, "--default-voice", voice]), {
      env: { ...systemEnvironment(), HF_HOME: dirname(dirname(binary)), HF_ENDPOINT: "offline:", HF_HUB_DISABLE_IMPLICIT_TOKEN: "1" },
      stdin: "ignore", stdout: "ignore", stderr: "pipe", windowsHide: true,
    });
    const record = join(dir, `engine-${own.pid}`);
    const kill = () => {
      agent.destroy();
      own.kill("SIGKILL");
      rmSync(record, { force: true });
    };
    process.once("exit", kill);
    const gone = own.exited.then(() => {
      process.off("exit", kill);
      agent.destroy();
      rmSync(record, { force: true });
      if (child === own) running = child = undefined;
      if (httpAgent === agent) httpAgent = undefined;
    });
    const timer = setTimeout(kill, startMs);
    try {
      writeFileSync(record, String(process.pid));
      const url = await listening(own.stderr);
      if (url) return { url, agent };
      throw Error("The voice engine did not start");
    } catch (error) {
      kill();
      await gone;
      throw error;
    } finally { clearTimeout(timer); }
  }

  function load(voice?: SpeechVoice) {
    const loading = running ??= start(voice);
    loading.catch(() => { if (running === loading) running = undefined; });
    return loading;
  }

  async function stop() {
    clearTimeout(idle);
    const own = child;
    const agent = httpAgent;
    running = child = httpAgent = undefined;
    agent?.destroy();
    own?.kill("SIGKILL");
    await own?.exited;
  }

  function rest() {
    clearTimeout(idle);
    if (!active && running) idle = setTimeout(() => void stop(), idleMs);
  }

  // Loads the model ahead of a reply. A failure shows when the reply is spoken.
  function wake(voice?: SpeechVoice) {
    if (installed()) void load(voice).then(rest, () => {});
  }

  // Streams the text as WAV while the engine makes it.
  async function* speak(text: string, voice: SpeechVoice, signal: AbortSignal): AsyncGenerator<Uint8Array> {
    const ended = Promise.withResolvers<void>();
    const before = queue;
    queue = before.then(() => ended.promise);
    active++;
    clearTimeout(idle);
    try {
      await until(before, signal);
      const { url, agent } = await until(load(voice), signal);
      try {
        const response = await post(`${url}/tts`, { text, voice_url: voice }, signal, agent);
        if (response.statusCode !== 200) throw Error(`The voice engine answered ${response.statusCode}`);
        yield* response;
      } catch (error) {
        // An interrupted engine stays warm. One that failed or stopped answering is replaced.
        if (!signal.aborted || signal.reason?.name === "TimeoutError") void stop();
        throw error;
      }
    } finally {
      active--;
      ended.resolve();
      rest();
    }
  }

  // A killed companion can leave its engine running. The record names the engine's PID and holds its owner's.
  async function stopLeftovers() {
    for (const name of await readdir(dir).catch(() => [])) {
      const pid = Number(/^engine-(\d+)$/.exec(name)?.[1]);
      const record = join(dir, name);
      if (!pid || alive(Number(await readFile(record, "utf8").catch(() => "")))) continue;
      // Another program can have this PID by now.
      const command = await commandLine(pid);
      if (command.includes(dir) && /pocket-tts(\.exe)?"? serve /.test(command)) {
        try { process.kill(pid, "SIGKILL"); } catch { /* it just exited */ }
      }
      await rm(record, { force: true });
    }
  }

  return { installed, wake, speak, stop, stopLeftovers };
}
