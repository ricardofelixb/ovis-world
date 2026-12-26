import { expect, test } from "bun:test";
import { existsSync, readdirSync } from "node:fs";
import { mkdir, mkdtempDisposable, rm, symlink } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { startFakeOvis } from "../fake-ovis";
import { testProfile } from "../profile";
import { fakeEngine, running, until } from "./fake-engine";

// The whole companion, with a game that only collects its frames.
async function companion(root: string, PATH = process.env.PATH) {
  const child = Bun.spawn([process.execPath, join(import.meta.dir, "../../src/main.ts")], {
    env: { PATH, ...testProfile(root) }, stdout: "pipe", stderr: "inherit",
  });
  const { value } = await child.stdout.getReader().read();
  const [, , port, token] = new TextDecoder().decode(value).trim().split(" ");
  const ws = new WebSocket(`ws://127.0.0.1:${port}`);
  const frames: Record<string, any>[] = [];
  let audio = 0;
  const send = (type: string, data = {}) => ws.send(JSON.stringify({ v: 1, type, ...data }));
  ws.onopen = () => send("hello", { token, protocol: "ovis-world-ipc", major: 1, minor: 0, game_version: "test" });
  ws.onmessage = ({ data }) => {
    if (typeof data !== "string") return void audio++;
    const frame = JSON.parse(data);
    if (frame.type === "heartbeat") send("heartbeat");
    frames.push(frame);
  };
  await until(() => frames.some(f => f.type === "world.snapshot"));
  async function preview() {
    send("speech.preview", { voice: "eve", confirm_id: "sample" });
    await until(() => frames.some(f => f.type === "speech.preview.audio" && f.final));
  }
  return { child, frames, send, preview, audio: () => audio };
}

test("a preview plays with no Ovis host at all", async () => {
  await using dir = await mkdtempDisposable(join(tmpdir(), "voice companion "));
  await using engine = await fakeEngine(dir.path);
  const { child, frames, preview, audio, send } = await companion(dir.path);
  expect(engine.starts).toBeEmpty();
  await preview();
  expect(frames.find(f => f.type === "speech.preview.audio" && f.final)).toMatchObject({ confirm_id: "sample", error: "" });
  expect(audio()).toBeGreaterThan(0);
  send("bye");
  expect(await child.exited).toBe(0);
  await until(async () => !await running(engine.starts[0]!.pid));
});

test("agents can speak as soon as the engine is installed, and no longer once it is removed", async () => {
  await using dir = await mkdtempDisposable(join(tmpdir(), "voice companion "));
  const ovis = await startFakeOvis("night-shift");
  await Bun.write(join(dir.path, "ovis-world/config.json"), JSON.stringify({ url: ovis.url }));
  await using engine = await fakeEngine(dir.path);
  await rm(engine.dir, { recursive: true });
  const { child, frames, send } = await companion(dir.path);
  try {
    const last = (collection: "agents" | "machines", key: string) => frames.flatMap(f =>
      f.type === "world.snapshot" ? [f[collection][key]] : (f.ops ?? []).filter((op: any) => op.collection === collection && op.key === key).map((op: any) => op.value)).at(-1);
    const state = () => [last("agents", "conv:local:solar")?.capabilities.speak, !!last("machines", "local")?.speech];
    await until(() => state()[0] !== undefined);
    expect(state()).toEqual([false, false]);
    await engine.install();
    await until(() => state().every(value => value === true));
    await rm(engine.dir, { recursive: true });
    await until(() => state().every(value => value === false));
    expect(engine.starts).toBeEmpty();
    send("bye");
    await child.exited;
  } finally {
    child.kill();
    await ovis.close();
  }
}, 10_000);

test("the game hears whether voices are installed, and removing them deletes only the voice folder", async () => {
  await using dir = await mkdtempDisposable(join(tmpdir(), "voice companion "));
  const none = await companion(dir.path);
  await until(() => none.frames.some(f => f.type === "voices.status"));
  const absent = none.frames.find(f => f.type === "voices.status")!;
  expect(absent).toMatchObject({ state: "absent", received: 0 });
  expect(absent.total).toBeGreaterThan(355e6);
  none.send("bye");
  await none.child.exited;
  expect(existsSync(join(dir.path, "ovis-world"))).toBeFalse();

  await using engine = await fakeEngine(dir.path);
  await Bun.write(join(dir.path, "ovis-world/local-stt/model"), "keep");
  const { child, frames, send, preview } = await companion(dir.path);
  const last = () => frames.findLast(f => f.type === "voices.status");
  await until(() => last()?.state === "installed");
  await preview();
  send("voices.remove");
  await until(() => last()?.state === "absent");
  expect(readdirSync(join(dir.path, "ovis-world")).sort()).toEqual(["local-stt", "voice.lock"]);
  await until(async () => !await running(engine.starts[0]!.pid));
  send("bye");
  await child.exited;
});

test("the game hears which speech to text is missing", async () => {
  await using dir = await mkdtempDisposable(join(tmpdir(), "voice companion "));
  const ovis = await startFakeOvis("night-shift");
  await Bun.write(join(dir.path, "ovis-world/config.json"), JSON.stringify({ url: ovis.url }));
  const { child, frames, send } = await companion(dir.path);
  try {
    await until(() => frames.some(f => f.type === "voices.status" && f.dictation_missing === "local"));
    send("bye");
    await child.exited;
  } finally {
    child.kill();
    await ovis.close();
  }
}, 10_000);

test.each(["SIGTERM", "SIGINT", "SIGHUP", "SIGKILL"] as const)("the engine doesn't outlive a companion ended by %s", async signal => {
  await using dir = await mkdtempDisposable(join(tmpdir(), "voice companion "));
  await using engine = await fakeEngine(dir.path);
  // Without setpriv only the companion itself can stop its engine.
  const bin = join(dir.path, "bin");
  await mkdir(bin);
  await symlink(Bun.which("ps")!, join(bin, "ps"));
  const first = await companion(dir.path, bin);
  await first.preview();
  first.child.kill(signal);
  await first.child.exited;
  const { pid } = engine.starts[0]!;
  if (signal === "SIGKILL") {
    expect(await running(pid)).toBeTrue();
    const next = await companion(dir.path, bin);
    await until(async () => !await running(pid));
    next.child.kill();
    await next.child.exited;
  } else await until(async () => !await running(pid), 1000);
});
