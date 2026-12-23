import { afterEach, beforeEach, expect, test } from "bun:test";
import { existsSync, readdirSync } from "node:fs";
import { mkdtemp, rm, symlink, mkdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { voiceControl, type VoicesRequest } from "../../src/ipc/voices";
import { voiceInstaller } from "../../src/voice/install";
import { fakeDownload } from "../voice/fake-download";
import { until } from "../voice/fake-engine";

let root: string;
beforeEach(async () => { root = await mkdtemp(join(tmpdir(), "voice control ")); });
afterEach(async () => { await rm(root, { recursive: true, force: true }); });

// Sends one part of the model, then waits for `more`.
const slowly = (more: Promise<unknown>) => (path: string, bytes: Uint8Array) => path === "hub/model.safetensors"
  ? new Response(new ReadableStream({ async start(controller) {
    controller.enqueue(bytes.slice(0, 1000));
    await more;
    controller.enqueue(bytes.slice(1000));
    controller.close();
  } })) : undefined;

function control(installer: ReturnType<typeof voiceInstaller>, missing: () => "local" | "host" | "off" | undefined = () => undefined) {
  const owner = new AbortController();
  const frames: Record<string, unknown>[] = [];
  const voices = voiceControl(installer, missing, frame => frames.push(frame), owner.signal);
  const ask = (what: "install" | "cancel" | "remove") => voices.action({ type: `voices.${what}` } as VoicesRequest);
  return { ...voices, ask, frames, owner, last: () => frames.at(-1)! };
}
const settled = (c: ReturnType<typeof control>, state: string) => until(() => c.last().state === state && c.frames.length > 1);

test("an install starts only when asked, reports its progress and ends installed", async () => {
  const more = Promise.withResolvers<void>();
  using f = await fakeDownload(root, slowly(more.promise));
  const c = control(f);
  c.sync();
  c.sync();
  expect(c.frames).toEqual([{ type: "voices.status", state: "absent", received: 0, total: f.total }]);
  await Bun.sleep(20);
  expect(f.requests).toBeEmpty();
  c.ask("install");
  c.ask("install");
  expect(c.last()).toEqual({ type: "voices.status", state: "installing", received: 0, total: f.total });
  await until(() => c.last().received === f.release.archive.size + 1000);
  more.resolve();
  await settled(c, "installed");
  expect(c.last()).toEqual({ type: "voices.status", state: "installed", received: 0, total: f.total });
  expect(f.requests.filter(path => path === "hub/model.safetensors")).toHaveLength(1);
});

test("progress comes at most a few times a second", async () => {
  using f = await fakeDownload(root, (path, bytes) => path === "hub/model.safetensors"
    ? new Response(new ReadableStream({ async start(controller) {
      for (let at = 0; at < bytes.length; at += 5000) {
        controller.enqueue(bytes.slice(at, at + 5000));
        await Bun.sleep(10);
      }
      controller.close();
    } })) : undefined);
  const c = control(f);
  const began = performance.now();
  c.ask("install");
  await settled(c, "installed");
  const progress = c.frames.filter(frame => frame.state === "installing");
  expect(progress.length).toBeGreaterThan(1);
  expect(progress.length).toBeLessThanOrEqual(2 + (performance.now() - began) / 250);
});

test("cancel ends the download without an error, and only another click starts one", async () => {
  using f = await fakeDownload(root, slowly(new Promise(() => {})));
  const c = control(f);
  c.ask("cancel");
  c.ask("install");
  await until(() => f.requests.length === 2);
  c.ask("cancel");
  await settled(c, "absent");
  expect(c.last()).toEqual({ type: "voices.status", state: "absent", received: 0, total: f.total });
  expect(readdirSync(f.dir)).toBeEmpty();
  await Bun.sleep(50);
  expect(f.requests).toHaveLength(2);
});

test("losing the game cancels the download and leaves nothing behind", async () => {
  using f = await fakeDownload(root, slowly(new Promise(() => {})));
  const c = control(f);
  c.ask("install");
  await until(() => f.requests.length === 2);
  c.owner.abort();
  await c.idle();
  expect(readdirSync(f.dir)).toBeEmpty();
  c.ask("install");
  await c.idle();
  expect(f.requests).toHaveLength(2);
});

test("each failure names its reason, and a retry clears it", async () => {
  let answer: Response | undefined = new Response(null, { status: 503 });
  using f = await fakeDownload(root, path => path === "hub/model.safetensors" ? answer?.clone() : undefined);
  const c = control(f);
  const fails = async (error: string) => {
    c.ask("install");
    expect(c.last()).toEqual({ type: "voices.status", state: "installing", received: 0, total: f.total });
    await until(() => c.last().state === "absent");
    expect(c.last()).toEqual({ type: "voices.status", state: "absent", received: 0, total: f.total, error });
  };
  await fails("network");
  answer = new Response("other");
  await fails("checksum");
  answer = undefined;
  const target = join(f.dir, "partial/hub/model.safetensors.part");
  await mkdir(dirname(target), { recursive: true });
  await rm(target, { force: true });
  await symlink("/dev/full", target);
  await fails("disk-full");
  await rm(f.dir, { recursive: true });
  await Bun.write(f.dir, "a file is in the way");
  await fails("failed");
  await rm(f.dir);
  c.ask("install");
  await settled(c, "installed");
  expect(c.last().error).toBeUndefined();
});

test("a PC that can't run the engine is unsupported, before or after trying", async () => {
  using f = await fakeDownload(root, undefined, "exit 1");
  const c = control(f);
  c.ask("install");
  await settled(c, "unsupported");
  expect(c.last().error).toBeUndefined();
  const none = control(voiceInstaller({ dir: f.dir, release: null, stop: async () => {} }));
  none.sync();
  expect(none.frames).toEqual([{ type: "voices.status", state: "unsupported", received: 0, total: 0 }]);
});

test("remove deletes the voices, and says when it couldn't", async () => {
  using f = await fakeDownload(root);
  let broken = true;
  const c = control({ ...f, async remove() {
    if (broken) throw Error("locked");
    await f.remove();
  } });
  c.ask("install");
  await settled(c, "installed");
  c.ask("remove");
  await until(() => c.last().error);
  expect(c.last()).toMatchObject({ state: "installed", error: "remove-failed" });
  broken = false;
  c.ask("remove");
  await settled(c, "absent");
  expect(c.last().error).toBeUndefined();
  expect(existsSync(f.dir)).toBeFalse();
});

test("the status follows another World's install and the speech to text this PC lacks", async () => {
  using f = await fakeDownload(root);
  let missing: "local" | undefined;
  const c = control(f, () => missing);
  c.sync();
  missing = "local";
  c.sync();
  expect(c.last()).toMatchObject({ state: "absent", dictation_missing: "local" });
  await f.install();
  c.sync();
  expect(c.last()).toMatchObject({ state: "installed", dictation_missing: "local" });
  expect(c.frames).toHaveLength(3);
});
