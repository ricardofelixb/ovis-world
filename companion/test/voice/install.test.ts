import { expect, test } from "bun:test";
import { existsSync, readdirSync } from "node:fs";
import { chmod, mkdir, mkdtemp, readFile, rm, symlink } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { dataDirectory } from "../../src/platform/config";
import { engineBuild } from "../../src/platform/voice";
import { engineBinary, voiceInstaller, voiceRelease, type VoiceRelease } from "../../src/voice/install";
import { SPEECH_VOICES } from "../../src/voice/speech";
import { fakeDownload } from "./fake-download";

async function tempInstall() {
  const root = await mkdtemp(join(tmpdir(), "voice install $-"));
  return { root, dir: join(root, "voice"), async [Symbol.asyncDispose]() {
    await chmod(root, 0o700);
    await rm(root, { recursive: true, force: true });
  } };
}

test("installs the engine and model files only when asked, and reports every byte", async () => {
  await using t = await tempInstall();
  using f = await fakeDownload(t.root);
  expect(f.status()).toBe("absent");
  expect(f.requests).toBeEmpty();
  const progress: [number, number][] = [];
  const installing = f.install(undefined, (...bytes) => progress.push(bytes));
  expect(f.status()).toBe("installing");
  await installing;
  expect(f.status()).toBe("installed");
  const home = dirname(dirname(engineBinary(t.dir, f.release)));
  expect(await readFile(join(home, "hub/embeddings/vera.safetensors"), "utf8")).toBe("vera");
  expect(readdirSync(t.dir)).toEqual([home.slice(t.dir.length + 1)]);
  expect(existsSync(join(home, "engine.tar.gz"))).toBeFalse();
  expect(progress.at(-1)).toEqual([f.total, f.total]);
  expect(progress.every(([received], i) => !i || received >= progress[i - 1]![0])).toBeTrue();
  await f.install();
  expect(f.requests).toHaveLength(3);
});

test("a file that doesn't match its sha256 never installs, and a retry fetches only what is missing", async () => {
  await using t = await tempInstall();
  let damaged = true;
  using f = await fakeDownload(t.root, (path, bytes) => damaged && path === "hub/model.safetensors" ? new Response(Buffer.alloc(bytes.length, "other")) : undefined);
  await expect(f.install()).rejects.toMatchObject({ reason: "checksum" });
  expect(f.status()).toBe("absent");
  damaged = false;
  const progress: number[] = [];
  await f.install(undefined, received => progress.push(received));
  expect(f.status()).toBe("installed");
  expect(progress.at(-1)).toBe(f.total);
  expect(f.requests).toEqual(["engine.tar.gz", "hub/model.safetensors", "hub/model.safetensors", "hub/embeddings/vera.safetensors"]);
});

test.each(["short", "long"])("a %s file fails its check", async kind => {
  await using t = await tempInstall();
  using f = await fakeDownload(t.root, (path, bytes) => path.startsWith("hub") ? new Response(kind === "short" ? bytes.slice(1) : Buffer.concat([bytes, bytes])) : undefined);
  await expect(f.install()).rejects.toMatchObject({ reason: "checksum" });
  expect(f.status()).toBe("absent");
});

test.each(["refused", "stalled", "cut", "unavailable"])("a %s connection is a network failure and a retry works", async kind => {
  await using t = await tempInstall();
  let broken = true;
  using f = await fakeDownload(t.root, (path, bytes) => {
    if (!broken || path !== "hub/model.safetensors") return;
    if (kind === "unavailable") return new Response(null, { status: 503 });
    return new Response(new ReadableStream({ start(controller) {
      controller.enqueue(bytes.slice(0, 1000));
      if (kind === "cut") setTimeout(() => controller.error(Error("cut")), 20);
    } }));
  });
  const { url } = f.release.files[0]!;
  if (kind === "refused") f.release.files[0]!.url = "http://127.0.0.1:1/model";
  await expect(f.install()).rejects.toMatchObject({ reason: "network" });
  expect(f.status()).toBe("absent");
  broken = false;
  f.release.files[0]!.url = url;
  await f.install();
  expect(f.status()).toBe("installed");
});

test("cancelling stops the download, keeps nothing and allows a retry", async () => {
  await using t = await tempInstall();
  let slow = true;
  using f = await fakeDownload(t.root, (path, bytes) => slow && path === "hub/model.safetensors"
    ? new Response(new ReadableStream({ start(controller) { controller.enqueue(bytes.slice(0, 1000)); } })) : undefined);
  const cancel = new AbortController();
  const installing = f.install(cancel.signal, received => { if (received > f.release.archive.size) cancel.abort(); });
  await expect(installing).rejects.toMatchObject({ name: "AbortError" });
  expect(f.status()).toBe("absent");
  expect(readdirSync(t.dir)).toBeEmpty();
  slow = false;
  await f.install();
  expect(f.status()).toBe("installed");
});

test("a killed download never looks installed, and the next install finishes it", async () => {
  await using t = await tempInstall();
  using f = await fakeDownload(t.root, (path) => path === "hub/model.safetensors" && f.requests.length < 3
    ? new Response(new ReadableStream({ start(controller) { controller.enqueue(Buffer.from("model")); } })) : undefined);
  const child = Bun.spawn([process.execPath, "-e", `
    const { voiceInstaller } = await import(${JSON.stringify(join(import.meta.dir, "../../src/voice/install.ts"))});
    await voiceInstaller({ dir: process.argv[1], release: JSON.parse(process.argv[2]), stop: async () => {} })
      .install(new AbortController().signal, () => {});
  `, t.dir, JSON.stringify(f.release)], { stderr: "inherit" });
  while (f.requests.length < 2 && child.exitCode === null) await Bun.sleep(5);
  await Bun.sleep(50);
  child.kill("SIGKILL");
  await child.exited;
  expect(readdirSync(t.dir)).not.toBeEmpty();
  expect(f.status()).toBe("absent");
  await f.install();
  expect(f.status()).toBe("installed");
  expect(f.requests.filter(path => path === "engine.tar.gz")).toHaveLength(1);
});

test("a full disk is reported as such and frees what was written", async () => {
  await using t = await tempInstall();
  using f = await fakeDownload(t.root);
  const target = join(t.dir, "partial/hub/model.safetensors.part");
  await mkdir(dirname(target), { recursive: true });
  await symlink("/dev/full", target);
  await expect(f.install()).rejects.toMatchObject({ reason: "disk-full" });
  expect(f.status()).toBe("absent");
  expect(readdirSync(t.dir)).toBeEmpty();
  await f.install();
  expect(f.status()).toBe("installed");
});

test("a folder that can't be written is neither a full disk nor the network", async () => {
  await using t = await tempInstall();
  using f = await fakeDownload(t.root);
  await Bun.write(t.dir, "a file is in the way");
  await expect(f.install()).rejects.toMatchObject({ reason: "failed" });
  expect(f.status()).toBe("absent");
});

test("a PC that can't run the engine is unsupported before the large files are fetched", async () => {
  await using t = await tempInstall();
  using f = await fakeDownload(t.root, undefined, "echo 'GLIBC_2.34 not found' >&2; exit 1");
  await expect(f.install()).rejects.toMatchObject({ reason: "unsupported" });
  expect(f.requests).toEqual(["engine.tar.gz"]);
  const none = voiceInstaller({ dir: t.dir, release: null, stop: async () => {} });
  expect(none.status()).toBe("unsupported");
  await expect(none.install(AbortSignal.timeout(1000), () => {})).rejects.toMatchObject({ reason: "unsupported" });
});

test("remove stops the engine first and deletes only the voice folder", async () => {
  await using t = await tempInstall();
  using f = await fakeDownload(t.root);
  await f.install();
  await Bun.write(join(t.root, "local-stt/model"), "keep");
  let running = "";
  const installer = voiceInstaller({ dir: t.dir, release: f.release, stop: async () => { running = installer.status(); } });
  await installer.remove();
  expect(running).toBe("installed");
  expect(installer.status()).toBe("absent");
  expect(readdirSync(t.root).sort()).toEqual(["build", "local-stt", "voice.lock"]);
  await installer.remove();
  await f.install();
  expect(f.status()).toBe("installed");
});

test("remove cancels a running install", async () => {
  await using t = await tempInstall();
  using f = await fakeDownload(t.root, (path, bytes) => path === "hub/model.safetensors"
    ? new Response(new ReadableStream({ start(controller) { controller.enqueue(bytes.slice(0, 1000)); } })) : undefined);
  const outcome = f.install().then(() => undefined, (error: unknown) => error);
  while (f.requests.length < 2) await Bun.sleep(5);
  await f.remove();
  expect(await outcome).toMatchObject({ name: "AbortError" });
  expect(existsSync(t.dir)).toBeFalse();
});

test("the pinned release has a build for each PC that can run it, and every voice from the open repository", () => {
  for (const [platform, arch] of [["linux", "x64"], ["linux", "arm64"], ["darwin", "x64"], ["darwin", "arm64"], ["win32", "x64"]] as const) {
    const release = voiceRelease(engineBuild(platform, arch, () => true))!;
    expect(release.archive.url).toStartWith("https://github.com/kyutai-labs/pocket-tts/releases/download/v4.0.1/pocket-tts-3.3.0-");
    expect(release.archive.path).toEndWith(platform === "win32" ? ".zip" : ".tar.gz");
    expect(release.files).toHaveLength(2 + SPEECH_VOICES.length);
    for (const voice of SPEECH_VOICES) expect(release.files.filter(file => file.path.endsWith(`/embeddings/${voice}.safetensors`))).toHaveLength(1);
    for (const { url, path, sha256, size } of release.files) {
      const [, commit, file] = /^https:\/\/huggingface\.co\/kyutai\/pocket-tts-without-voice-cloning\/resolve\/([0-9a-f]{40})\/(.+)$/.exec(url)!;
      expect(path).toBe(`hub/models--kyutai--pocket-tts-without-voice-cloning/snapshots/${commit}/${file}`);
      expect(sha256).toMatch(/^[0-9a-f]{64}$/);
      expect(size).toBeGreaterThan(0);
    }
    const bytes = [release.archive, ...release.files].reduce((sum, file) => sum + file.size, 0);
    expect(bytes).toBeGreaterThan(355e6);
    expect(bytes).toBeLessThan(365e6);
  }
  expect(voiceRelease(engineBuild("win32", "arm64", () => true))).toBeNull();
  expect(voiceRelease(engineBuild("linux", "x64", () => false))).toBeNull();
  expect(voiceRelease(engineBuild("linux", "arm64", () => false))).not.toBeNull();
});

test("World's data folder is its own on every system", () => {
  expect(dataDirectory({ XDG_DATA_HOME: "/data" }, "linux")).toBe("/data/ovis-world");
  expect(dataDirectory({ XDG_DATA_HOME: "relative" }, "linux")).toEndWith("/.local/share/ovis-world");
  expect(dataDirectory({ XDG_DATA_HOME: "/data" }, "darwin")).toEndWith("/Library/Application Support/ovis-world");
  expect(dataDirectory({ LOCALAPPDATA: "/local", XDG_DATA_HOME: "/data" }, "win32")).toBe("/local/ovis-world");
});

// Another World on this PC, with the same data folder.
const otherWorld = (dir: string, release: VoiceRelease) => Bun.spawn([process.execPath, "-e", `
  const { voiceInstaller } = await import(${JSON.stringify(join(import.meta.dir, "../../src/voice/install.ts"))});
  const [dir, release] = JSON.parse(process.env.WORLD);
  await voiceInstaller({ dir, release, stop: async () => {} }).install(new AbortController().signal, () => {});
`], { env: { ...process.env, WORLD: JSON.stringify([dir, release]) }, stdout: "ignore", stderr: "ignore" });

test("a second World can't damage or delete the voices the first is installing", async () => {
  await using t = await tempInstall();
  const half = Promise.withResolvers<void>(), finish = Promise.withResolvers<void>();
  let models = 0;
  using f = await fakeDownload(t.root, (path, bytes) => {
    if (path !== "hub/model.safetensors") return;
    if (models++) return new Response(null, { status: 503 });
    return new Response(new ReadableStream({ async start(controller) {
      controller.enqueue(bytes.slice(0, 100_000));
      await finish.promise;
      controller.enqueue(bytes.slice(100_000));
      controller.close();
    } }));
  });
  const first = voiceInstaller({ dir: t.dir, release: f.release, stop: async () => {} });
  const installing = first.install(new AbortController().signal, received => { if (received > f.release.archive.size) half.resolve(); });
  await half.promise;
  const second = otherWorld(t.dir, f.release);
  await Promise.race([second.exited, Bun.sleep(300)]);
  await expect(f.remove()).rejects.toThrow();
  finish.resolve();
  await installing;
  expect(first.status()).toBe("installed");
  const model = join(dirname(dirname(engineBinary(t.dir, f.release))), "hub/model.safetensors");
  expect((await readFile(model)).equals(Buffer.alloc(300_000, "model"))).toBeTrue();
  expect(await second.exited).toBe(0);
  expect(f.requests).toHaveLength(3);
});

test("a World killed while installing doesn't block the next install", async () => {
  await using t = await tempInstall();
  const started = Promise.withResolvers<void>();
  let models = 0;
  using f = await fakeDownload(t.root, (path, bytes) => {
    if (path !== "hub/model.safetensors" || models++) return;
    started.resolve();
    return new Response(new ReadableStream({ start(controller) { controller.enqueue(bytes.slice(0, 1000)); } }));
  });
  const other = otherWorld(t.dir, f.release);
  await started.promise;
  other.kill("SIGKILL");
  await other.exited;
  await f.install();
  expect(f.status()).toBe("installed");
});
