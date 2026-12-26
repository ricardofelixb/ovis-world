import { expect, test } from "bun:test";
import { existsSync, readdirSync } from "node:fs";
import { mkdir, mkdtemp, rm, symlink } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { speechEngine } from "../../src/voice/engine";
import type { SpeechVoice } from "../../src/voice/speech";
import { fakeEngine, running, until, type Speak, type SpeechRequest } from "./fake-engine";

const never = new AbortController().signal;
// Bun 1.4 blocks on `rejects` until the promise settles, so take the outcome first.
const failure = (work: Promise<unknown>) => work.then(() => undefined, (error: unknown) => error);
async function fixture(speak?: Speak, options: { idleMs?: number; startMs?: number; loadMs?: number; ready?: boolean } = {}) {
  const root = await mkdtemp(join(tmpdir(), "voice engine $-"));
  const fake = await fakeEngine(root, speak, { startMs: options.loadMs, ready: options.ready });
  const engine = speechEngine({ dir: fake.dir, idleMs: options.idleMs, startMs: options.startMs });
  async function say(text: string, signal = never, voice: SpeechVoice = "vera") {
    let bytes = 0;
    for await (const part of engine.speak(text, voice, signal)) bytes += part.length;
    return bytes;
  }
  return { ...fake, engine, say, async [Symbol.asyncDispose]() {
    await engine.stop();
    await fake[Symbol.asyncDispose]();
    await rm(root, { recursive: true, force: true });
  } };
}
// A WAV that has begun but never ends.
const endless = () => new Response(new ReadableStream({ start(controller) { controller.enqueue(Buffer.from("RIFF")); } }));

test("starts on first use, on loopback, with its own model folder and nothing of the player's environment", async () => {
  const requests: SpeechRequest[] = [];
  process.env.HF_TOKEN = "synthetic-token";
  try {
    await using f = await fixture(request => { requests.push(request); return new Response("audio"); });
    expect(f.engine.installed()).toBeTrue();
    expect(f.starts).toBeEmpty();
    expect(await f.say("Déjà vu & more", never, "george")).toBe(5);
    await f.say("Again.");
    expect(requests).toEqual([{ text: "Déjà vu & more", voice: "george" }, { text: "Again.", voice: "vera" }]);
    expect(f.starts).toHaveLength(1);
    const { args, env } = f.starts[0]!;
    expect(args.join(" ")).toStartWith("serve --host 127.0.0.1 --port 0 --language english_drifting_26-09");
    expect(env.HF_HOME).toBe(join(f.binary, "../.."));
    expect(Object.keys(env).filter(key => !["HF_HOME", "HF_ENDPOINT", "HF_HUB_DISABLE_IMPLICIT_TOKEN"].includes(key))).toBeEmpty();
    expect(env.HF_ENDPOINT).not.toMatch(/^https?:/);
  } finally { delete process.env.HF_TOKEN; }
});

test("without an install it never starts, and an install takes effect at once", async () => {
  await using f = await fixture();
  await rm(f.dir, { recursive: true });
  expect(f.engine.installed()).toBeFalse();
  f.engine.wake();
  await expect(f.say("Hi.")).rejects.toThrow();
  expect(f.starts).toBeEmpty();
  await f.install();
  expect(f.engine.installed()).toBeTrue();
  expect(await f.say("Hi.")).toBeGreaterThan(44);
});

test("a request waits for the engine to load, and for the one before it to end", async () => {
  const order: string[] = [], gate = Promise.withResolvers<void>();
  await using f = await fixture(async ({ text }) => {
    order.push(text);
    if (text === "One.") await gate.promise;
    return new Response(text);
  }, { loadMs: 150 });
  f.engine.wake();
  const first = f.say("One."), second = f.say("Two.");
  await until(() => order.length);
  await Bun.sleep(50);
  expect(order).toEqual(["One."]);
  gate.resolve();
  expect(await Promise.all([first, second])).toEqual([4, 4]);
  expect(order).toEqual(["One.", "Two."]);
  expect(f.starts).toHaveLength(1);
});

test("audio arrives as it is made", async () => {
  await using f = await fixture(endless);
  const cancel = new AbortController();
  const audio = f.engine.speak("One.", "vera", cancel.signal)[Symbol.asyncIterator]();
  expect(Buffer.from((await audio.next()).value!).toString()).toBe("RIFF");
  cancel.abort();
  await expect(audio.next()).rejects.toThrow();
});

test.each(["while it loads", "in its queue", "before its audio", "mid-audio"])("interrupting a request %s frees the next one and keeps the engine warm", async when => {
  const signals: AbortSignal[] = [];
  await using f = await fixture(({ text }, signal) => {
    if (text === "Next.") return new Response("audio");
    signals.push(signal);
    return when === "before its audio" ? new Promise(() => {}) : endless();
  }, { loadMs: when === "while it loads" ? 300 : 0 });
  const cancel = new AbortController(), blocker = new AbortController();
  const ahead = when === "in its queue" ? f.say("Blocker.", blocker.signal).catch(() => {}) : undefined;
  const cut = f.say("One.", cancel.signal);
  const outcome = failure(cut);
  await until(() => when === "while it loads" ? f.starts.length : signals.length);
  await Bun.sleep(30);
  const next = f.say("Next.");
  cancel.abort();
  expect(await outcome).toBeDefined();
  if (ahead) {
    await Bun.sleep(50);
    expect(signals).toHaveLength(1);
    blocker.abort();
    await ahead;
  }
  expect(await next).toBe(5);
  if (when !== "while it loads") await until(() => signals.every(signal => signal.aborted));
  expect(f.starts).toHaveLength(1);
});

test("a crash during a reply fails that request, and the next one starts a new engine", async () => {
  let crash = true;
  await using f = await fixture(() => crash ? endless() : new Response("audio"));
  const cut = f.say("One.");
  const outcome = failure(cut);
  await until(() => f.starts.length);
  await Bun.sleep(50);
  process.kill(f.starts[0]!.pid, "SIGKILL");
  expect(await outcome).toBeDefined();
  crash = false;
  expect(await f.say("Two.")).toBe(5);
  expect(f.starts).toHaveLength(2);
});

test("an engine that exits or hangs while it loads fails the request, and the next one tries again", async () => {
  await using f = await fixture(undefined, { ready: false, startMs: 300 });
  await expect(f.say("One.")).rejects.toThrow("voice engine");
  expect(await running(f.starts[0]!.pid)).toBeFalse();
  await Bun.write(f.binary, "#!/bin/sh\nexit 1\n");
  // A failed wake stays quiet.
  f.engine.wake();
  await Bun.sleep(50);
  await expect(f.say("Two.")).rejects.toThrow("voice engine");
  expect(readdirSync(f.dir).filter(name => name.startsWith("engine-"))).toBeEmpty();
});

test("stops after a quiet spell, also when it was only woken, and starts again on demand", async () => {
  await using f = await fixture(undefined, { idleMs: 200 });
  f.engine.wake();
  await until(() => f.starts.length);
  await until(async () => !await running(f.starts[0]!.pid));
  await f.say("One.");
  await Bun.sleep(100);
  await f.say("Two.");
  await Bun.sleep(130);
  expect(await running(f.starts[1]!.pid)).toBeTrue();
  await until(async () => !await running(f.starts[1]!.pid));
  expect(f.starts).toHaveLength(2);
});

test("a long request isn't a quiet spell", async () => {
  await using f = await fixture(async () => { await Bun.sleep(400); return new Response("audio"); }, { idleMs: 150 });
  f.engine.wake();
  expect(await f.say("One.")).toBe(5);
});

test("stop ends a running or loading engine and waits until it is gone", async () => {
  await using f = await fixture(undefined, { loadMs: 200 });
  const loading = failure(f.say("One."));
  await until(() => f.starts.length);
  await f.engine.stop();
  expect(await loading).toBeDefined();
  expect(await running(f.starts[0]!.pid)).toBeFalse();
  await f.say("Two.");
  await f.engine.stop();
  expect(await running(f.starts[1]!.pid)).toBeFalse();
});

// Runs an engine in its own companion-like process.
async function owner(f: Awaited<ReturnType<typeof fixture>>, code: string, env: Record<string, string | undefined> = process.env) {
  const child = Bun.spawn([process.execPath, "-e", `
    const { speechEngine } = await import(${JSON.stringify(join(import.meta.dir, "../../src/voice/engine.ts"))});
    const engine = speechEngine({ dir: ${JSON.stringify(f.dir)} });
    ${code}`], { env, stderr: "inherit", stdout: "pipe" });
  return child;
}
const speakOnce = `for await (const _ of engine.speak("Hi.", "vera", new AbortController().signal)); console.log("ready"); setInterval(() => {}, 1000);`;

test("a leftover engine of a killed companion is stopped at the next start, but no other process", async () => {
  await using f = await fixture();
  // Without setpriv, as on macOS and Windows, a kill can leave the engine behind.
  const bin = join(f.dir, "../bin");
  await mkdir(bin, { recursive: true });
  await symlink(Bun.which("ps")!, join(bin, "ps"));
  const killed = await owner(f, speakOnce, { PATH: bin });
  await killed.stdout.getReader().read();
  const leftover = f.starts[0]!.pid;
  killed.kill("SIGKILL");
  await killed.exited;
  await Bun.sleep(100);
  expect(await running(leftover)).toBeTrue();
  // Another World's engine, and a PID that now belongs to another program.
  const other = await owner(f, speakOnce);
  await other.stdout.getReader().read();
  const stranger = Bun.spawn(["sleep", "30"]);
  await Bun.write(join(f.dir, `engine-${stranger.pid}`), String(killed.pid));
  try {
    await f.engine.stopLeftovers();
    await until(async () => !await running(leftover));
    expect(await running(f.starts[1]!.pid)).toBeTrue();
    expect(await running(stranger.pid)).toBeTrue();
    expect(readdirSync(f.dir).filter(name => name.startsWith("engine-"))).toEqual([`engine-${f.starts[1]!.pid}`]);
  } finally { other.kill("SIGKILL"); stranger.kill(); }
});

test.if(!!Bun.which("setpriv"))("on Linux the engine dies with a killed companion", async () => {
  await using f = await fixture();
  const child = await owner(f, speakOnce);
  await child.stdout.getReader().read();
  child.kill("SIGKILL");
  await until(async () => !await running(f.starts[0]!.pid), 1000);
});

test("the engine is gone when its owner exits", async () => {
  await using f = await fixture();
  const child = await owner(f, `${speakOnce.replace("setInterval(() => {}, 1000);", "")} process.exit(0);`);
  expect(await child.exited).toBe(0);
  await until(async () => !await running(f.starts[0]!.pid), 1000);
  expect(existsSync(join(f.dir, `engine-${f.starts[0]!.pid}`))).toBeFalse();
});

test("an engine that stops answering is replaced after the deadline", async () => {
  let stuck = true;
  await using f = await fixture(() => stuck ? new Promise(() => {}) : new Response("audio"));
  await expect(f.say("One.", AbortSignal.timeout(400))).rejects.toThrow();
  stuck = false;
  expect(await f.say("Two.")).toBe(5);
  expect(f.starts).toHaveLength(2);
});

test("a proxy for the internet isn't used to reach the engine", async () => {
  await using f = await fixture();
  const child = await owner(f, speakOnce, { ...process.env, http_proxy: "http://127.0.0.1:1", HTTP_PROXY: "http://127.0.0.1:1" });
  expect(new TextDecoder().decode((await child.stdout.getReader().read()).value)).toBe("ready\n");
  child.kill();
});

test("wake preloads the requested default voice when spawning a cold engine", async () => {
  await using f = await fixture();
  f.engine.wake("george");
  await until(() => f.starts.length === 1);
  expect(f.starts[0]!.args).toContain("--default-voice");
  expect(f.starts[0]!.args[f.starts[0]!.args.indexOf("--default-voice") + 1]).toBe("george");
  expect(await f.say("Ready.", never, "george")).toBeGreaterThan(44);
});
