import { mkdirSync, mkdtempSync, readdirSync, rmSync } from "node:fs";
import { constants, tmpdir } from "node:os";
import { resolve } from "node:path";
import { parseArgs } from "node:util";
import config from "../../review/shots.yaml";

type Entry = {
  id: string; camera: string; time: number; weather: string; fixture: string;
  preset?: string; resolution?: string; rmse?: number; graybox?: boolean;
};

function defaultWorld(name: string) {
  if (name === "harness") return "testbench";
  if (name === "desk-closeups") return "studio";
  if (name.startsWith("selva-")) return "selva";
  return "meridian";
}

export function suite(name: string, world: string = defaultWorld(name), preset?: string) {
  const entries: Entry[] = config.suites[name];
  if (!Array.isArray(entries) || !entries.length || !["meridian", "selva", "testbench", "studio"].includes(world)) {
    throw Error(`Unknown suite or world: ${name} / ${world}`);
  }
  return entries.map(entry => {
    const atmosphere = ["city", "time-weather"].includes(name) || name.startsWith("selva-");
    const shot = { ...config.defaults, ...entry, world, ...(atmosphere && { atmosphere }) };
    shot.preset = preset ?? shot.preset;
    if (!["low", "medium", "high", "ultra"].includes(shot.preset)) throw Error("Invalid preset");
    if (!/^[\w-]+$/.test(shot.id) || !/^shot_\w+$/.test(shot.camera)) throw Error("Invalid shot name");
    return { ...shot, graybox: world === "testbench" || !!entry.graybox };
  });
}

export function options() {
  const { values, positionals } = parseArgs({ args: Bun.argv.slice(2), allowPositionals: true,
    options: { world: { type: "string" }, preset: { type: "string" } } });
  if (positionals.length !== 1) throw Error("Expected a name [--world WORLD] [--preset PRESET]");
  return { name: positionals[0], ...values };
}

export function run(...cmd: string[]) {
  const result = Bun.spawnSync(cmd);
  const stderr = result.stderr.toString();
  if (!result.success || /^(SCRIPT )?ERROR:/m.test(stderr)) throw Error(`${cmd[0]} failed: ${stderr}`);
  return result.stdout.toString().trim();
}

// Keep the tag inside the evidence so copying or renaming it cannot drop the tag.
export function markGraybox(...paths: string[]) {
  run("magick", "mogrify", "-set", "comment", "ovis:graybox", "-define", "png:exclude-chunk=date,time", ...paths);
}

export type Shot = ReturnType<typeof suite>[number];
export const fps = 30;

async function stopRender(pid: number) {
  // Bash waits for its foreground child. Signal the group and let both EXIT traps run.
  try {
    process.kill(-pid, "SIGTERM");
    for (let i = 0; i < 40; i++) {
      await Bun.sleep(50);
      process.kill(-pid, 0);
    }
    process.kill(-pid, "SIGKILL");
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ESRCH") throw error;
  }
}

async function renderAttempt(cmd: string[], limitMs: number) {
  // Own both mktemp directories even if a forced kill prevents shell cleanup.
  const temp = mkdtempSync(`${tmpdir()}/render-`);
  // Detached renders don't receive signals sent to the CLI's foreground group.
  const signals = ["SIGINT", "SIGTERM", "SIGHUP"] as const;
  const cancel = Promise.withResolvers<null>();
  let exitCode: number | undefined;
  function interrupt(signal: NodeJS.Signals) {
    exitCode ??= 128 + constants.signals[signal];
    cancel.resolve(null);
  }
  for (const signal of signals) process.on(signal, interrupt);
  const timer = setTimeout(cancel.resolve, limitMs, null);
  try {
    const child = Bun.spawn(cmd, {
      detached: true, stdout: "ignore", stderr: "pipe", env: { ...process.env, TMPDIR: temp },
    });
    const done = Promise.all([child.exited, child.stderr.text()]);
    const result = await Promise.race([done, cancel.promise]);
    if (result === null) {
      await stopRender(child.pid);
      await done;
    }
    return result;
  } finally {
    clearTimeout(timer);
    for (const signal of signals) process.off(signal, interrupt);
    rmSync(temp, { recursive: true, force: true });
    if (exitCode !== undefined) process.exit(exitCode);
  }
}

export async function capture(shot: Shot, output: string, clip?: string, frames = 0, limitMs = 120_000 + frames * 500) {
  const cmd = ["bash", "tools/review/render.sh", "--fixed-fps", String(fps), "--quit-after", String(90 + frames), "--",
    JSON.stringify({ ...shot, clip, frames }), resolve(output)];
  if (process.platform === "win32") { run(...cmd); return; }

  for (let attempt = 0; attempt < 2; attempt++) {
    const result = await renderAttempt(cmd, limitMs);
    if (result) {
      const [code, stderr] = result;
      if (code !== 0 || /^(SCRIPT )?ERROR:/m.test(stderr)) throw Error(`bash failed: ${stderr}`);
      return;
    }
    if (clip) {
      for (const file of readdirSync(output)) if (/^\d{4}\.png$/.test(file)) rmSync(`${output}/${file}`);
    } else rmSync(output, { force: true });
  }
  throw Error(`Shot ${shot.id} timed out twice after ${limitMs}ms per attempt`);
}

async function render(shot: Shot, output: string) {
  rmSync(output, { force: true });
  await capture(shot, output);
  if (shot.graybox) markGraybox(output);
  if (run("magick", "identify", "-format", "%wx%h", output) !== shot.resolution) {
    throw Error(`Unexpected render dimensions: ${output}`);
  }
}

if (import.meta.main) {
  const { name, world, preset } = options();
  const shots = suite(name, world, preset);
  const dir = `review/out/${name}`;
  mkdirSync(dir, { recursive: true });
  rmSync(`${dir}/capture.json`, { force: true });
  const commit = run("git", "rev-parse", "--short", "HEAD");
  const driver = run("nvidia-smi", "--query-gpu=driver_version", "--format=csv,noheader").split("\n")[0];
  for (const shot of shots) await render(shot, `${dir}/${shot.id}.png`);
  if (name === "harness") {
    mkdirSync(`${dir}/repeat`, { recursive: true });
    for (const shot of shots) await render(shot, `${dir}/repeat/${shot.id}.png`);
  }
  await Bun.write(`${dir}/capture.json`, JSON.stringify({ commit, driver, world, preset, shots }, null, 2));
}
