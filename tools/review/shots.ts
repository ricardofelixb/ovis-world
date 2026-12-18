import { mkdirSync, rmSync } from "node:fs";
import { resolve } from "node:path";
import { parseArgs } from "node:util";
import config from "../../review/shots.yaml";

type Entry = {
  id: string; camera: string; time: number; weather: string; fixture: string;
  preset?: string; resolution?: string; rmse?: number; graybox?: boolean;
};

export function suite(name: string, world = name === "harness" ? "testbench" : "meridian", preset?: string) {
  const entries: Entry[] = config.suites[name];
  if (!Array.isArray(entries) || !entries.length || !["meridian", "testbench"].includes(world)) {
    throw Error(`Unknown suite or world: ${name} / ${world}`);
  }
  return entries.map(entry => {
    const shot = { ...config.defaults, ...entry, world };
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

export type Shot = ReturnType<typeof suite>[number];
export const fps = 30;

export function render(shot: Shot, output: string) {
  rmSync(output, { force: true });
  run("bash", "tools/review/render.sh", "--fixed-fps", String(fps), "--quit-after", "90", "--",
    JSON.stringify(shot), resolve(output));
  if (run("magick", "identify", "-format", "%wx%h", output) !== shot.resolution) {
    throw Error(`Unexpected render dimensions: ${output}`);
  }
}

if (import.meta.main) {
  const { name, world, preset } = options();
  const shots = suite(name, world, preset);
  const dir = `review/out/${name}`;
  mkdirSync(dir, { recursive: true });
  for (const shot of shots) {
    const path = `${dir}/${shot.id}.png`;
    render(shot, path);
    console.log(path);
  }
}
