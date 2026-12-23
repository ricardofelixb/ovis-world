import assert from "node:assert/strict";
import { mkdir, mkdtemp, readdir, rm, symlink } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { startFakeOvis } from "../fake-ovis";
import { testProfile } from "../profile";

const source = process.argv[2]!;
const trace = source === "trace";
const files = trace ? [] : (await readdir(source)).filter(f => f.endsWith(".txt")).sort();
assert(trace || files.length, "expected synthetic .txt fixtures");
const fixtures = await Promise.all(files.map(f => Bun.file(join(source, f)).text()));
const output = resolve("review/out/terminal");
if (!trace) await mkdir(output, { recursive: true });
const root = await mkdtemp(join(tmpdir(), "terminal-"));
const project = join(root, "game");
// Keep the frame audit limited to the terminal observer, without activity watches.
const host = await startFakeOvis("night-shift", { detachedWatch: false, requireToken: true, geometry: { cols: 120, rows: 36 } });
const samples: number[] = [];
let count = 0;
let stream: Promise<void> | undefined;
const inject = (data: string) => host.emit({ type: "pty-data", pane_id: "p1", data });
async function burst() {
  const start = performance.now();
  for (let i = 1; i <= 100; i++) {
    await Bun.sleep(Math.max(0, start + i * 1000 / 30 - performance.now()));
    inject(`\x1b[H\x1b[2K${i}:${Date.now()}`);
  }
}
function advance() {
  if (trace) { stream = burst(); return; }
  const lines = fixtures[count++]!.trimEnd().split("\n");
  assert(lines.length <= 34 && lines.every(s => s.length <= 116 && !s.includes("\x1b")));
  inject("\x1b[2J\x1b[?25l" + lines.map((line, i) =>
    `\x1b[${i + 2};3H${i === 0 ? "\x1b[1;38;2;255;199;129m" : "\x1b[0m"}${line}`).join(""));
}

try {
  // Like tools/review/render.sh, set no_focus before X11 creates the window.
  await mkdir(project);
  for (const file of await readdir("game")) {
    if (!["override.cfg", "synthetic-only"].includes(file)) await symlink(resolve("game", file), join(project, file));
  }
  await symlink(resolve("companion"), join(root, "companion"));
  await Bun.write(join(project, "override.cfg"), "[display]\nwindow/size/no_focus=true\n");
  await Bun.write(join(project, "synthetic-only"), "");
  await Bun.write(join(root, "ovis-world/config.json"), JSON.stringify({ url: host.url, token_env: "OVIS_TOKEN" }));
  const game = Bun.spawn(["tools/render-godot.sh", "--path", project,
    "--resolution", "1920x1080", "--audio-driver", "Dummy", "--disable-vsync", "--script",
    "res://tests/terminal/present.gd", "--", trace ? "trace" : String(files.length), output], {
    env: { ...process.env, ...testProfile(root), OVIS_TOKEN: host.token }, stdout: "pipe",
    timeout: 45000, killSignal: "SIGTERM",
  });
  // Give headless-wayland.sh time to stop Godot and its private compositor.
  const watchdog = setTimeout(() => game.kill("SIGKILL"), 50000);
  try {
    let buffer = "";
    for await (const chunk of game.stdout) {
      const lines = (buffer + new TextDecoder().decode(chunk)).split("\n");
      buffer = lines.pop()!;
      for (const line of lines) {
        if (line === "inject") advance();
        if (line.startsWith("present ")) {
          const [, sent, drawn] = line.split(" ");
          samples.push(Number(drawn) - Number(sent));
        }
      }
    }
    assert.equal(await game.exited, 0);
  } finally {
    clearTimeout(watchdog);
    if (game.exitCode === null) game.kill();
    await game.exited;
    await stream;
  }
  assert(host.log.frames.every(f => f.type === "role" ? f.mode === "observe" :
    f.type === "attach" ? f.flow_control === "ack" && !("keep_size" in f) : ["pty-ack", "detach"].includes(f.type)));
} finally {
  await host.close();
  await rm(root, { recursive: true });
}

if (trace) {
  samples.sort((a, b) => a - b);
  const p95 = samples[Math.ceil(samples.length * 0.95) - 1]!;
  console.log(`30 Hz, ${samples.length}/100 presented, byte to frame_post_draw p95 ${p95} ms`);
  assert(samples.length >= 90 && samples[0]! >= 0 && p95 < 100);
} else {
  for (const [i, fixture] of fixtures.entries()) {
    for (const light of ["night", "day"]) {
      const path = join(output, `${i + 1}-${light}.png`);
      // Crop just inside the glass at the native 1920x1080 stool framing.
      const image = await Bun.$`magick ${path} -crop 1630x906+145+87 +repage -colorspace Gray -negate -resize 200% png:-`.quiet();
      const ocr = await Bun.$`tesseract stdin stdout --psm 6 < ${image.stdout}`.quiet();
      const normalize = (text: string) => text.trim().replace(/\s+/g, " ");
      const expected = normalize(fixture);
      const actual = normalize(ocr.text());
      let row = Array.from({ length: expected.length + 1 }, (_, j) => j);
      for (const char of actual) {
        const next = [row[0]! + 1];
        for (let j = 0; j < expected.length; j++) next.push(Math.min(next[j]! + 1,
          row[j + 1]! + 1, row[j]! + Number(char !== expected[j])));
        row = next;
      }
      const score = 100 * (1 - row.at(-1)! / expected.length);
      console.log(`${files[i]} ${light}: ${score.toFixed(2)}% (${path})`);
      if (score < 99) process.exitCode = 1;
    }
  }
}
