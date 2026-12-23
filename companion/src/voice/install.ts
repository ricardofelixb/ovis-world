import { Database } from "bun:sqlite";
import { existsSync } from "node:fs";
import { mkdir, open, rename, rm } from "node:fs/promises";
import { dirname, join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { dataDirectory } from "../platform/config";
import { ENGINE_FILE, engineBuild, tar, type EngineBuild } from "../platform/voice";
import type { SpeechVoice } from "./speech";

// Names the installed folder. Change it with any pinned file below.
const VERSION = "3.3.0";
export const LANGUAGE = "english_drifting_26-09";
const REPOSITORY = "kyutai/pocket-tts-without-voice-cloning";

// Size and sha256 of each voice, from Hugging Face's file metadata at the revision the engine pins.
const VOICES: Record<SpeechVoice, [number, string]> = {
  alba: [6195000, "c4b3ecd97dd76b6bc8a3998e68f4bd2476a5dce92a731cc961b6d5a4a0859473"],
  anna: [7817016, "b6837cf1820ce1043bce7d9488cc5e8bd73ac512b777abbdce5658464882512f"],
  azelma: [7964472, "f04a125d02a7957ce01a8b0ae19e6b90bd7a6d847483b5e4961f2a33cf398a34"],
  bill_boerst: [6735672, "56502d425c4bd022f30ace035b326d49935cb1d34bf622e70292f941e504e432"],
  caro_davy: [5261112, "019153c222fbb5df5fe0b51247274a1771f9bbce5e13c6acb2db771b19c678d9"],
  charles: [6195000, "0b1703502fc3d12d47df793221a1c3993feb9ac87e36a65e52d39d627442ac25"],
  cosette: [6195000, "2190cb5839ef36b73220391de95ff4452eb05c4c5cd1d6a8580b70874599f6c2"],
  eponine: [6932280, "f7b20fdf62426b500e05e44bf499be9801d08261818eedd5718e3816506a373b"],
  eve: [6539064, "686c39a581db32ddd5370be5678c95c2feba213b7d6c14b807e16c1712654ef9"],
  fantine: [6539064, "39fc53a081cc63cba3392aaee6c9c85b569d52b5f0ecc74e9e7768693cb158ee"],
  george: [6244152, "9488e52f813f1352b199982942c65e451684f27ba87e906c692a1cfb2817d2d6"],
  jane: [7374648, "d1dff33451b6237afc836aa9d9684fdab1d219c07a3b3f2555cb60a49af8a24d"],
  jean: [6195000, "7ef660c1265f23a0556b5f576e8a8e91a0f567222973f4893275cc3cebc1b06c"],
  javert: [6195000, "9bf0591ddc552648e62d03a15b2bdca73d21de907c7b3dd65c795ecf9571c6c1"],
  marius: [6195000, "d2aa0f747b097a5d5dabdf76001a62143760ffae755b1b1766cc8c00c4eb1a5c"],
  mary: [6195000, "63c01c5b30bf78f896082cb15ef1ef14ebc71b407e4719763b9da7985c3c935a"],
  michael: [7276344, "18e6dd8c308be98749e33d1ee6c095a49fd3310728258e2fd50969d150e7a95e"],
  paul: [6981432, "ea6c340a2b3f6ca5ea3fcde4112e04bf189fbbf35c810ea570c71bba759ca358"],
  peter_yearsley: [3737392, "e615b7787a2644ffa7bb546b7a4c71a655612dcc902f80561c5852682d73e41f"],
  stuart_bell: [5261112, "59ddc0024e227c33282ca4461ef56ea1eacf17e8874f4cfe086224f586a896ac"],
  vera: [6735672, "6a81706428f8459b77a14da223c4bcae3c2b6c2a1f34329a7fe4ec13bc7ff866"],
};

export interface VoiceFile { url: string; path: string; size: number; sha256: string }
export interface VoiceRelease { folder: string; archive: VoiceFile; files: VoiceFile[] }

export function voiceRelease(build: EngineBuild | null = engineBuild()): VoiceRelease | null {
  if (!build) return null;
  const folder = `pocket-tts-${VERSION}-${build.triple}`, archive = `${folder}.${build.ext}`;
  // The engine reads each file at the revision it pins from this Hugging Face cache layout.
  const model = (commit: string, file: string, size: number, sha256: string): VoiceFile => ({ size, sha256,
    url: `https://huggingface.co/${REPOSITORY}/resolve/${commit}/${file}`,
    path: `hub/models--${REPOSITORY.replace("/", "--")}/snapshots/${commit}/${file}` });
  return {
    folder,
    archive: { path: archive, url: `https://github.com/kyutai-labs/pocket-tts/releases/download/v4.0.1/${archive}`, size: build.size, sha256: build.sha256 },
    files: [
      model("a5ce31f3eba7a3b0cb9c24ba2015b098f278eaae", `languages/${LANGUAGE}/model.safetensors`, 217448348,
        "2aefba9c907ac3396543810e1a8a76dea1dae41cdcbc70a42117d6cdffae17ce"),
      model("00eac05ed3d16bdc3f6b5d598874019c34a89214", "languages/english_2026-09/tokenizer.json", 245020,
        "f498428e1eafee50492f7be13dc9bfafcfc12e508cd0eb1b01c92ecd5d8c6687"),
      ...Object.entries(VOICES).map(([voice, [size, sha256]]) =>
        model("a3055dcb533cf2ec90458008a01e7cef550bae2a", `languages/${LANGUAGE}/embeddings/${voice}.safetensors`, size, sha256)),
    ],
  };
}

export const voiceDirectory = () => join(dataDirectory(process.env), "voice");
export const engineBinary = (dir: string, release: VoiceRelease) => join(dir, VERSION, release.folder, ENGINE_FILE);

export class VoiceInstallError extends Error {
  constructor(readonly reason: "network" | "checksum" | "disk-full" | "unsupported" | "failed", options?: ErrorOptions) {
    super(`Voice install failed: ${reason}`, options);
  }
}
const network = (cause: unknown): never => { throw new VoiceInstallError("network", { cause }); };

async function download({ url, size, sha256 }: VoiceFile, target: string, signal: AbortSignal, stallMs: number, arrived: (bytes: number) => void) {
  await mkdir(dirname(target), { recursive: true });
  const file = await open(`${target}.part`, "w");
  const stalled = new AbortController();
  const timer = setTimeout(() => stalled.abort(), stallMs);
  try {
    const response = await fetch(url, { signal: AbortSignal.any([signal, stalled.signal]) }).catch(network);
    if (!response.ok || !response.body) return network(`HTTP ${response.status}`);
    const reader = response.body.getReader();
    const hash = new Bun.CryptoHasher("sha256");
    let count = 0;
    for (;;) {
      const { done, value } = await reader.read().catch(network);
      if (done) break;
      timer.refresh();
      count += value.length;
      if (count > size) {
        void reader.cancel().catch(() => {});
        break;
      }
      hash.update(value);
      if ((await file.write(value)).bytesWritten !== value.length) throw new VoiceInstallError("disk-full");
      arrived(count);
    }
    if (count !== size || hash.digest("hex") !== sha256) throw new VoiceInstallError("checksum");
    await file.sync();
  } finally {
    clearTimeout(timer);
    await file.close();
  }
  await rename(`${target}.part`, target);
}

// Every World on this PC shares the folder, so only one may change it at a time. The system frees
// SQLite's lock if its World dies. The file sits beside the folder because removing deletes the folder.
async function lock(dir: string, signal: AbortSignal) {
  await mkdir(dirname(dir), { recursive: true });
  for (;;) {
    signal.throwIfAborted();
    const db = new Database(`${dir}.lock`);
    try {
      db.run("BEGIN EXCLUSIVE");
      return db;
    } catch (error) {
      db.close();
      if ((error as { code?: string }).code !== "SQLITE_BUSY") throw error;
    }
    await sleep(100, undefined, { signal });
  }
}

// Nothing here runs by itself. Without an install there is no speech, never a silent download.
export function voiceInstaller({ dir = voiceDirectory(), release = voiceRelease(), stop, stallMs = 30_000 }: {
  dir?: string; release?: VoiceRelease | null; stop: () => Promise<void>; stallMs?: number;
}) {
  const partial = join(dir, "partial");
  const total = release ? release.files.reduce((sum, file) => sum + file.size, release.archive.size) : 0;
  let running: { done: Promise<void>; cancel: AbortController } | undefined;

  function status(): "unsupported" | "absent" | "installing" | "installed" {
    if (!release) return "unsupported";
    if (running) return "installing";
    return existsSync(engineBinary(dir, release)) ? "installed" : "absent";
  }

  async function fetchAll({ folder, archive, files }: VoiceRelease, signal: AbortSignal, onProgress: (received: number, total: number) => void) {
    let before = 0;
    for (const file of [archive, ...files]) {
      signal.throwIfAborted();
      const target = join(partial, file.path);
      // Only a verified file has its final name, so a retry can keep it.
      if (!existsSync(target)) await download(file, target, signal, stallMs, bytes => onProgress(before + bytes, total));
      onProgress(before += file.size, total);
      if (file !== archive) continue;
      const unpack = Bun.spawn([tar(), "-xf", target, "-C", partial], { stdin: "ignore", stdout: "ignore", stderr: "pipe", windowsHide: true });
      const [code, log] = await Promise.all([unpack.exited, unpack.stderr.text()]);
      if (code) throw new VoiceInstallError(/no space/i.test(log) ? "disk-full" : "failed", { cause: log });
      // A CPU or system library the build can't use shows here, before the large files.
      const check = Bun.spawn([join(partial, folder, ENGINE_FILE), "--version"], { stdin: "ignore", stdout: "ignore", stderr: "ignore", windowsHide: true });
      if (await check.exited) throw new VoiceInstallError("unsupported");
    }
    signal.throwIfAborted();
    await rm(join(partial, archive.path));
    const home = dirname(dirname(engineBinary(dir, release!)));
    await rm(home, { recursive: true, force: true });
    await rename(partial, home);
  }

  async function run(signal: AbortSignal, onProgress: (received: number, total: number) => void) {
    if (!release) throw new VoiceInstallError("unsupported");
    let held: Database | undefined;
    try {
      held = await lock(dir, signal);
      // Another World can have installed it during the wait.
      if (!existsSync(engineBinary(dir, release))) await fetchAll(release, signal, onProgress);
    } catch (error) {
      const code = (error as NodeJS.ErrnoException).code ?? "";
      const failure = error instanceof VoiceInstallError ? error
        : new VoiceInstallError(["ENOSPC", "EDQUOT"].includes(code) ? "disk-full" : "failed", { cause: error });
      if (held && (signal.aborted || failure.reason === "disk-full")) await rm(partial, { recursive: true, force: true }).catch(() => {});
      signal.throwIfAborted();
      throw failure;
    } finally {
      held?.close();
    }
  }

  function install(signal: AbortSignal, onProgress: (received: number, total: number) => void): Promise<void> {
    if (running) return running.done;
    const cancel = new AbortController();
    const done = run(AbortSignal.any([signal, cancel.signal]), onProgress).finally(() => { running = undefined; });
    running = { done, cancel };
    return done;
  }

  async function remove() {
    running?.cancel.abort();
    await running?.done.catch(() => {});
    // Fails if another World is still installing.
    using _held = await lock(dir, AbortSignal.timeout(1000));
    await stop();
    await rm(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
  }

  return { status, install, remove, total };
}
