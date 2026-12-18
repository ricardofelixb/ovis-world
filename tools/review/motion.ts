import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { capture, fps, markGraybox, options, run, suite } from "./shots";

const { name, world, preset } = options();
const paths = new Map([
  ["harness-orbit", "harness"], ["arrival", "night"],
  ["approach", "night"], ["reactions", "close-ups"],
]);
const source = paths.get(name);
if (!source) throw Error(`Unknown clip: ${name}`);
const shot = suite(source, world, preset)[0];
const frames = 2 * fps;
const dir = "review/out/motion";
mkdirSync(dir, { recursive: true });
const temp = mkdtempSync(`${dir}/frames-`);
const output = `${dir}/${name}`;
try {
  capture(shot, temp, name, frames);
  const samples = Array.from({ length: 5 }, (_, i) => Math.round(i * (frames - 1) / 4));
  run("magick", "montage", ...samples.map(i => `${temp}/${String(i).padStart(4, "0")}.png`),
    "-tile", "5x1", "-geometry", "320x180+1+1", `${output}.png`);
  if (shot.graybox) markGraybox(`${output}.png`);
  run("ffmpeg", "-v", "error", "-y", "-framerate", String(fps), "-i", `${temp}/%04d.png`,
    "-c:v", "libx264", "-threads", "1", "-pix_fmt", "yuv420p", "-crf", "16",
    "-metadata", `comment=${shot.graybox ? "ovis:graybox" : name}`, `${output}.mp4`);
  console.log(`${output}.mp4 ${output}.png`);
} finally {
  rmSync(temp, { recursive: true });
}
