import { mkdirSync, rmSync } from "node:fs";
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
  return "meridian";
}

export function suite(name: string, world: string = defaultWorld(name), preset?: string) {
  const entries: Entry[] = config.suites[name];
  if (!Array.isArray(entries) || !entries.length || !["meridian", "testbench", "studio"].includes(world)) {
    throw Error(`Unknown suite or world: ${name} / ${world}`);
  }
  return entries.map(entry => {
    const atmosphere = ["city", "time-weather"].includes(name);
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

export function capture(shot: Shot, output: string, clip?: string, frames = 0) {
  run("bash", "tools/review/render.sh", "--fixed-fps", String(fps), "--quit-after", String(90 + frames), "--",
    JSON.stringify({ ...shot, clip, frames }), resolve(output));
}

function render(shot: Shot, output: string) {
  rmSync(output, { force: true });
  capture(shot, output);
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
  for (const shot of shots) render(shot, `${dir}/${shot.id}.png`);
  if (name === "harness") {
    mkdirSync(`${dir}/repeat`, { recursive: true });
    for (const shot of shots) render(shot, `${dir}/repeat/${shot.id}.png`);
  }
  await Bun.write(`${dir}/capture.json`, JSON.stringify({ commit, driver, world, preset, shots }, null, 2));
}
