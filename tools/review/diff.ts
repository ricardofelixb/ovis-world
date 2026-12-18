import { existsSync } from "node:fs";
import { markGraybox, options, run, suite } from "./shots";

export function compare(image: string, reference: string, threshold: number, diff = "null:") {
  const result = Bun.spawnSync(["magick", "compare", "-metric", "RMSE", "-precision", "12", reference, image, diff]);
  // ImageMagick returns 1 for nonidentical images and prints raw (normalized) error.
  const metric = result.stderr.toString().trim();
  const error = Number(metric.match(/\(([\d.e+-]+)\)$/i)?.[1]);
  if (![0, 1].includes(result.exitCode) || !Number.isFinite(error) || !(error <= threshold)) {
    throw Error(`${image}: RMSE ${metric} against ${reference}, limit ${threshold}`);
  }
  console.log(`${image}: RMSE ${error} against ${reference}`);
  return error;
}

if (import.meta.main) {
  const { name, world, preset } = options();
  const defaults = suite(name);
  const dir = `review/out/${name}`;
  const capture = await Bun.file(`${dir}/capture.json`).json();
  const shots = suite(name, world ?? capture.world, preset ?? capture.preset);
  if (JSON.stringify(shots) !== JSON.stringify(capture.shots)) throw Error(`Re-render stale suite: ${name}`);

  const tiles = shots.flatMap(s => {
    const label = `${name} | ${s.camera} | ${s.time}h ${s.weather} | ${s.preset} | ${s.resolution} | ${s.fixture}\n` +
      `${s.world}${s.graybox ? " GRAYBOX" : ""} | ${capture.commit} | driver ${capture.driver}`;
    return ["-label", label, `${dir}/${s.id}.png`];
  });
  run("magick", "montage", "-font", run("fc-match", "-f", "%{file}", "sans"), "-pointsize", "14",
    ...tiles, "-tile", "2x", "-geometry", "640x360+8+8", `${dir}/contact.png`);
  if (shots.some(s => s.graybox)) markGraybox(`${dir}/contact.png`);
  console.log(`${dir}/contact.png`);

  for (const [i, shot] of shots.entries()) {
    const image = `${dir}/${shot.id}.png`;
    if (name === "harness") compare(image, `${dir}/repeat/${shot.id}.png`, shot.rmse);
    const variant = shot.world !== defaults[i].world || shot.preset !== defaults[i].preset;
    const folder = variant ? `${name}/${shot.world}-${shot.preset}` : name;
    const reference = `review/baselines/${folder}/${shot.id}.png`;
    if (variant && !existsSync(reference)) {
      console.warn(`No baseline for override: ${reference}`);
      continue;
    }
    const diff = `${dir}/${shot.id}.diff.png`;
    compare(image, reference, shot.rmse, diff);
    if (shot.graybox) markGraybox(diff);
  }
}
