import assert from "node:assert/strict";
import { existsSync, mkdirSync, readFileSync, realpathSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { basename, dirname, isAbsolute, join, resolve } from "node:path";
import { phaseStarts, runName, runRoot, type Run } from "./vr-evidence";

const phases = ["Lift and scale", "Travel and another floor", "Desk and laptop", "Voice and return to the lift"];
const wrapper = "tools/headless-wayland.sh";
const sockets = ["wivrn/comp_ipc", "wivrn_comp_ipc"];

function godot(path: string) {
  return ["tools/godot.sh", "--display-driver", "wayland", "--path", "game",
    "--xr-mode", "on", "--rendering-method", "mobile", "--", "--vr-path", path];
}

function isSocket(path: string) {
  return statSync(path, { throwIfNoEntry: false })?.isSocket() ?? false;
}

function manifest() {
  const { HOME, XR_RUNTIME_JSON, XDG_CONFIG_HOME, XDG_CONFIG_DIRS } = process.env;
  const arch = { x64: "x86_64", arm64: "aarch64", ia32: "i686" }[process.arch as "x64" | "arm64" | "ia32"];
  const candidates = XR_RUNTIME_JSON ? [XR_RUNTIME_JSON] :
    [XDG_CONFIG_HOME || join(HOME ?? "/", ".config"), ...(XDG_CONFIG_DIRS || "/etc/xdg").split(":"), "/etc"]
      .filter(isAbsolute).flatMap(dir => [arch && `active_runtime.${arch}.json`, "active_runtime.json"]
        .filter(Boolean).map(file => join(dir, "openxr", "1", file)));
  const selected = candidates.find(existsSync);
  assert(selected, "No OpenXR runtime manifest. Select WiVRn or set XR_RUNTIME_JSON.");
  const path = realpathSync(selected);
  const { file_format_version, runtime } = JSON.parse(readFileSync(path, "utf8"));
  const library = runtime?.library_path;
  assert(file_format_version === "1.0.0" && typeof library === "string" && /wivrn/i.test(basename(library)),
    "The selected OpenXR runtime manifest is not WiVRn.");
  // WiVRn's installed manifest normally points to a package-relative library.
  const installed = library.includes("/") ? existsSync(resolve(dirname(path), library)) :
    (process.env.LD_LIBRARY_PATH ?? "").split(":").filter(isAbsolute).some(dir => existsSync(join(dir, library))) ||
    (Bun.which("ldconfig") && Bun.spawnSync(["ldconfig", "-p"]).stdout.toString().split("\n")
      .some(line => line.trimStart().startsWith(`${library} `)));
  assert(installed, "WiVRn's OpenXR runtime library is missing.");
  return path;
}

function endpoints(host: string) {
  const xr = sockets.filter(name => isSocket(join(host, name)));
  assert(xr.length, "WiVRn compositor socket is missing. Start WiVRn and connect the headset.");
  // Godot uses PulseAudio on Linux, including on PipeWire hosts via pipewire-pulse.
  assert(isSocket(join(host, "pulse/native")), "No local PulseAudio socket in XDG_RUNTIME_DIR. Start PulseAudio or pipewire-pulse.");
  return [...xr, "pulse/native", ...(isSocket(join(host, "pipewire-0")) ? ["pipewire-0"] : [])];
}

function inside() {
  assert(process.platform === "linux", "VR sessions require Linux.");
  const { OVIS_VR_HOST_RUNTIME: host, XDG_RUNTIME_DIR: isolated, WAYLAND_DISPLAY: display } = process.env;
  assert(host && isolated && display && /^wayland-[\w-]+$/.test(display) && realpathSync(isolated) !== host &&
    process.env.OVIS_HEADLESS_WAYLAND === "required" && !["DISPLAY", "WAYLAND_SOCKET", "SWAYSOCK"].some(k => k in process.env) &&
    statSync(isolated).mode % 512 === 0o700 && isSocket(join(isolated, display)) &&
    realpathSync(join(isolated, display)) === join(realpathSync(isolated), display), "Headless Wayland isolation refused.");
  for (const name of endpoints(host)) {
    const target = join(isolated, name);
    mkdirSync(dirname(target), { recursive: true });
    symlinkSync(join(host, name), target);
  }
}

async function markers(stdout: ReadableStream<Uint8Array>, notify: (line: string) => void) {
  const decoder = new TextDecoder();
  let partial = "";
  for await (const chunk of stdout) {
    const lines = (partial + decoder.decode(chunk, { stream: true })).split("\n");
    partial = (lines.pop() ?? "").slice(0, 64);
    for (const line of lines) if (line.length < 64) notify(line.trimEnd());
  }
}

export async function timeRoute(child: { stdout: ReadableStream<Uint8Array>; exited: Promise<number>;
  exitCode: number | null; signalCode: string | number | null; kill: () => void }, durationMs: number | null,
  cue: (phase: string, elapsedMs: number) => void): Promise<Pick<Run, "status" | "elapsedMs" | "phaseMs">> {
  let started: number | undefined;
  const phaseMs: number[] = [];
  const elapsed = () => started === undefined ? 0 : Math.floor(performance.now() - started);
  const timers: ReturnType<typeof setTimeout>[] = [];
  let status: Run["status"] = "not-ready";
  let elapsedMs = 0;
  let stopped = false;
  function stop(next: typeof status) {
    if (stopped) return;
    stopped = true;
    status = next;
    elapsedMs = elapsed();
    for (const timer of timers) clearTimeout(timer);
    if (child.exitCode === null && child.signalCode === null) child.kill();
  }
  const cancel = () => stop("interrupted");
  for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"] as const) process.on(signal, cancel);
  const startup = setTimeout(() => stop("not-ready"), 120_000);
  timers.push(startup);
  const reading = markers(child.stdout, line => {
    if (stopped) return;
    if (line === "OVIS_VR_ROUTE interrupted") return cancel();
    if (line !== "OVIS_VR_ROUTE ready") return;
    if (started !== undefined) return cancel();
    clearTimeout(startup);
    started = performance.now();
    if (durationMs === null) return;
    phases.forEach((phase, index) => {
      const publish = () => { phaseMs.push(elapsed()); cue(phase, phaseMs[index]); };
      if (index === 0) publish();
      else timers.push(setTimeout(publish, durationMs * phaseStarts[index]));
    });
    const deadline = () => {
      if (elapsed() < durationMs) timers.push(setTimeout(deadline, durationMs - elapsed()));
      else stop(child.exitCode === null && child.signalCode === null ? "complete" : "interrupted");
    };
    timers.push(setTimeout(deadline, durationMs));
  }).catch(cancel);
  try {
    const [exit] = await Promise.all([child.exited, reading]);
    stop(started === undefined ? "not-ready" : durationMs === null && exit === 0 ? "complete" : "interrupted");
    return { status, elapsedMs, phaseMs };
  } finally {
    for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"] as const) process.off(signal, cancel);
  }
}

function git(...args: string[]) {
  const result = Bun.spawnSync(["git", ...args]);
  assert(result.exitCode === 0, "Cannot read the repository build.");
  return result.stdout.toString().trim();
}

async function launch() {
  assert(process.platform === "linux", "VR sessions require Linux.");
  const args = process.argv.slice(2);
  const { values } = (await import("node:util")).parseArgs({ args, options: {
    path: { type: "string" }, minutes: { type: "string" }, output: { type: "string" }, "dry-run": { type: "boolean" },
  } });
  const path = values.path;
  assert(path === "vr-desk" || path === "vr-arrival", "Use --path vr-desk or --path vr-arrival.");
  assert(values.minutes === undefined || (path === "vr-arrival" && /^(?:[1-9]|10)$/.test(values.minutes)),
    "Use --minutes 1 through 10 only with vr-arrival.");
  const minutes = path === "vr-arrival" ? Number(values.minutes ?? 10) : null;
  const output = values.output ?? "current";
  assert(runName.test(output), "--output must be a run directory name using lowercase letters, digits or hyphens.");
  if (values["dry-run"]) {
    console.log(`OVIS_HEADLESS_WAYLAND=required ${[wrapper, ...godot(path)].join(" ")}`);
    if (minutes !== null) phases.forEach((phase, index) => console.log(`${minutes * 60 * phaseStarts[index]}s ${phase}`));
    return;
  }
  const runtime = manifest();
  assert(Bun.which("sway"), "A working headless sway is required. No desktop fallback.");
  const runtimeDir = process.env.XDG_RUNTIME_DIR;
  assert(runtimeDir && isAbsolute(runtimeDir), "A local XDG_RUNTIME_DIR is required.");
  const host = realpathSync(runtimeDir);
  endpoints(host);
  const build = git("rev-parse", "HEAD");
  const clean = !git("status", "--porcelain");
  mkdirSync(runRoot, { recursive: true, mode: 0o700 });
  assert(realpathSync(runRoot) === resolve(runRoot), "VR evidence root must not use symlinks.");
  const dir = join(runRoot, output);
  mkdirSync(dir, { mode: 0o700 });
  const runId = crypto.randomUUID();
  console.log(`VR run ${runId} in ${dir}. Waiting for XR readiness.`);
  const child = Bun.spawn([wrapper, "tools/vr-session.sh", "--inside", path], {
    env: { ...process.env, OVIS_HEADLESS_WAYLAND: "required", OVIS_DISPLAY_DRIVER: "wayland",
      OVIS_VR_HOST_RUNTIME: host, XR_RUNTIME_JSON: runtime, OVIS_VR_RUN_ID: runId },
    stdin: "ignore", stdout: "pipe", stderr: "ignore",
  });
  const route = await timeRoute(child, minutes === null ? null : minutes * 60_000,
    (phase, ms) => console.log(`${(ms / 1000).toFixed(2)}s ${phase}`));
  writeFileSync(join(dir, "run.json"), JSON.stringify({ runId, build, clean, path, minutes, ...route }) + "\n", { flag: "wx", mode: 0o600 });
  if (route.status !== "complete") {
    console.error(route.status === "not-ready" ? "XR never became ready. Check headless sway, WiVRn and game route integration." : "VR route interrupted.");
    process.exitCode = 1;
  }
}

if (import.meta.main) {
  try {
    if (process.argv[2] === "--prepare-sockets" && process.argv.length === 3) inside();
    else await launch();
  } catch (error) {
    console.error(error instanceof Error ? error.message : "VR launch failed.");
    process.exitCode = 1;
  }
}
