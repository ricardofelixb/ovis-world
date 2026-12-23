import { dlopen } from "bun:ffi";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const windows = process.platform === "win32";
export const ENGINE_FILE = windows ? "pocket-tts.exe" : "pocket-tts";

export interface EngineBuild { triple: string; ext: string; size: number; sha256: string }

// Pocket TTS v4.0.1 release archives by `platform-arch`.
const BUILDS: Record<string, EngineBuild> = {
  "linux-x64": { triple: "x86_64-unknown-linux-gnu", ext: "tar.gz", size: 8641335, sha256: "9abff0aa138a804e44052952d8c3bdaae247fb267ca8f4b83fe178897d1a0559" },
  "linux-arm64": { triple: "aarch64-unknown-linux-gnu", ext: "tar.gz", size: 8172287, sha256: "2b9a727bffd86ea6d73370d675cbd91a7db118f11b7f5a60343c2d5da12b187a" },
  "darwin-x64": { triple: "x86_64-apple-darwin", ext: "tar.gz", size: 8376592, sha256: "f04baa94d4fc47a689cc9f11ca2b0ba869dc002f9e78e15d387c6ecaeb1d654b" },
  "darwin-arm64": { triple: "aarch64-apple-darwin", ext: "tar.gz", size: 7696220, sha256: "ee9ca6c7c000ee72c5846e3a8ba01d08f56636d94a614d2259c3f12b8fd69afa" },
  "win32-x64": { triple: "x86_64-pc-windows-msvc", ext: "zip", size: 7914990, sha256: "98753041f2e65744b989776f87bccb93f1f574a08afe1890c5427ec94cd6309c" },
};

function hasAvx2(): boolean {
  try {
    if (process.platform === "linux") return /\bavx2\b/.test(readFileSync("/proc/cpuinfo", "utf8"));
    if (process.platform === "darwin") return Bun.spawnSync(["/usr/sbin/sysctl", "-n", "hw.optional.avx2_0"]).stdout.toString().trim() === "1";
    const { symbols } = dlopen("kernel32.dll", { IsProcessorFeaturePresent: { args: ["u32"], returns: "i32" } });
    return symbols.IsProcessorFeaturePresent(40) !== 0; // PF_AVX2_INSTRUCTIONS_AVAILABLE
  } catch {
    return true; // The installer still runs the engine once before it downloads the model.
  }
}

/** The engine's build for this PC, or null when it can't run here. Its x86 builds need AVX2. */
export function engineBuild(platform: string = process.platform, arch: string = process.arch, avx2 = hasAvx2): EngineBuild | null {
  const build = BUILDS[`${platform}-${arch}`];
  return build && (arch !== "x64" || avx2()) ? build : null;
}

/** Windows ships a tar that reads zip. Another tar on PATH might not. */
export const tar = () => windows ? join(process.env.SystemRoot ?? "C:/Windows", "System32/tar.exe") : "tar";

/** Bun can't tie a child's life to its own. On Linux, setpriv makes the kernel kill the engine with the companion. */
export function tiedToParent(command: string[]): string[] {
  const setpriv = process.platform === "linux" && Bun.which("setpriv");
  return setpriv ? [setpriv, "--pdeathsig", "KILL", "--", ...command] : command;
}

/** The only variable the engine needs from the system: Windows sockets fail without it. */
export const systemEnvironment = (): Record<string, string> => windows ? { SystemRoot: process.env.SystemRoot ?? "C:\\Windows" } : {};

/** The command line of a running process, or "" when there is none. */
export async function commandLine(pid: number): Promise<string> {
  const query = windows
    ? ["powershell.exe", "-NoProfile", "-Command", `(Get-CimInstance Win32_Process -Filter 'ProcessId=${pid}').CommandLine`]
    : ["ps", "-ww", "-o", "command=", "-p", String(pid)];
  try {
    return await Bun.spawn(query, { stdin: "ignore", stdout: "pipe", stderr: "ignore", windowsHide: true }).stdout.text();
  } catch {
    return "";
  }
}
