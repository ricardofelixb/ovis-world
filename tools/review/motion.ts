import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { capture, fps, markGraybox, options, run, suite, type Shot } from "./shots";

const { name, world, preset } = options();
const paths = new Map([
  ["harness-orbit", "harness"], ["arrival", "wayfinding"],
  ["approach", "wayfinding"], ["reactions", "close-ups"], ["dusk-transition", "time-weather"],
]);
const sheep = ["approach-blocked", "working-typing", "done-celebration", "idle-coffee", "listening", "offline"];
for (const clip of name === "sheep-all" ? sheep : [name]) {
  if (sheep.includes(clip)) {
    const guest = suite("desk-closeups", "studio", preset).find(s => s.id === "day-guest");
    if (!guest) throw Error("Missing desk studio camera");
    await render(clip, { ...guest, resolution: "1280x720", sheep: true }, 4.5 * fps);
  } else {
    const source = paths.get(clip);
    if (!source) throw Error(`Unknown clip: ${clip}`);
    const shot = suite(source, world, preset)[0];
    const dusk = clip === "dusk-transition";
    if (dusk) shot.time = 18.75 - 10 / 3600;
    if (dusk || source === "wayfinding") shot.resolution = "1280x720";
    const seconds = dusk ? 20 : clip === "approach" ? 11 : clip === "arrival" ? 3 : 2;
    await render(clip, shot, seconds * fps);
  }
}

async function render(name: string, shot: Shot & { sheep?: boolean }, frames: number) {
  const dir = "review/out/motion";
  mkdirSync(dir, { recursive: true });
  const temp = mkdtempSync(`${dir}/frames-`);
  const output = `${dir}/${name}`;
  // An interrupted capture exits after stopping the render, bypassing finally.
  const cleanup = () => rmSync(temp, { recursive: true, force: true });
  process.once("exit", cleanup);
  try {
    await capture(shot, temp, name, frames);
    const samples = Array.from({ length: 5 }, (_, i) => Math.round(i * (frames - 1) / 4));
    run("magick", "montage", ...samples.map(i => `${temp}/${String(i).padStart(4, "0")}.png`),
      "-tile", "5x1", "-geometry", "320x180+1+1", `${output}.png`);
    if (shot.graybox) markGraybox(`${output}.png`);
    run("ffmpeg", "-v", "error", "-y", "-framerate", String(fps), "-i", `${temp}/%04d.png`,
      "-c:v", "libx264", "-threads", "1", "-pix_fmt", "yuv420p", "-crf", "16",
      "-metadata", `comment=${shot.graybox ? "ovis:graybox" : name}`, `${output}.mp4`);
    console.log(`${output}.mp4 ${output}.png`);
  } finally {
    process.off("exit", cleanup);
    cleanup();
  }
}
