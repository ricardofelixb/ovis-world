import { afterEach, beforeEach, expect, test } from "bun:test";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname } from "node:path";
import { capture, suite } from "../shots";

const posixTest = test.skipIf(process.platform === "win32");
const cwd = process.cwd();
const shot = suite("night")[0];
const limit = 300;
let dir: string;

beforeEach(() => {
  dir = mkdtempSync(`${tmpdir()}/capture-`);
  process.chdir(dir);
  mkdirSync("tools/review", { recursive: true });
  copyFileSync(`${import.meta.dir}/../render.sh`, "tools/review/render.sh");
  // Keep render.sh's foreground wait. Stand in for the Wayland wrapper and its child.
  writeFileSync("tools/render-godot.sh", `#!/usr/bin/env bash
set -eu
out=\${!#}
if [[ -d $out ]]; then out=$out/0000.png; fi
[[ ! -e $out ]] || { echo stale >&2; exit 1; }
echo attempt >> attempts
if [[ -e fail ]]; then echo broken >&2; exit 23; fi
if [[ -e retry && -e stopped ]]; then echo done > "$out"; exit 0; fi
echo partial > "$out"
runtime=$(mktemp -d)
trap 'rm -rf "$runtime"' EXIT
trap 'wait || true; echo stopped >> stopped; exit 143' TERM
sleep 2 &
echo "$PPID $$ $!" >> pids
printf '%s\\n' "$2" "$runtime" >> folders
wait
`, { mode: 0o755 });
});

afterEach(() => {
  process.chdir(cwd);
  rmSync(dir, { recursive: true, force: true });
});

function lines(path: string) {
  return readFileSync(path, "utf8").trim().split("\n");
}

function expectStopped(count: number, attempts = 2) {
  expect(lines("attempts")).toHaveLength(attempts);
  for (const pid of lines("pids").join(" ").split(" ")) {
    expect(() => process.kill(Number(pid), 0)).toThrow(/ESRCH/);
  }
  expect(lines("stopped")).toHaveLength(count);
  for (const folder of lines("folders")) expect(existsSync(folder)).toBeFalse();
}

for (const [signal, status] of [["SIGINT", 130], ["SIGTERM", 143], ["SIGHUP", 129]] as const) {
  posixTest(`${signal} stops the detached render before capture exits without retry`, async () => {
    const args = signal === "SIGHUP" ? [`${import.meta.dir}/../motion.ts`, "arrival"] : ["-e", `
      import { capture, suite } from ${JSON.stringify(`${import.meta.dir}/../shots.ts`)};
      await capture(suite("night")[0], "out.png");
    `];
    const child = Bun.spawn([process.execPath, ...args], { env: { ...process.env, TMPDIR: dir }, timeout: 4000 });
    for (let i = 0; i < 100 && !existsSync("folders"); i++) await Bun.sleep(10);
    expect(existsSync("folders")).toBeTrue();
    child.kill(signal);
    try {
      expect(await child.exited).toBe(status);
      expectStopped(1, 1);
      expect(existsSync(dirname(lines("folders")[0]))).toBeFalse();
      if (signal === "SIGHUP") expect(readdirSync("review/out/motion")).toEqual([]);
    } finally {
      // A failing regression test must not orphan its own render.
      const group = Number(lines("pids")[0].split(" ")[0]);
      try { process.kill(-group, "SIGTERM"); } catch { /* already gone */ }
    }
  });
}

posixTest("retry a frozen clip only after stopping the tree and discarding its frames", async () => {
  mkdirSync("clip");
  writeFileSync("retry", "");
  await capture(shot, "clip", "arrival", 1, limit);
  expectStopped(1);
  expect(lines("clip/0000.png")).toEqual(["done"]);
});

posixTest("two timeouts name the shot and limit and leave no partial still", async () => {
  await expect(capture(shot, "out.png", undefined, 0, limit)).rejects.toThrow(new RegExp(`${shot.id}.*${limit}ms`));
  expectStopped(2);
  expect(existsSync("out.png")).toBeFalse();
});

posixTest("ordinary errors fail immediately without retry", async () => {
  writeFileSync("fail", "");
  await expect(capture(shot, "out.png", undefined, 0, limit)).rejects.toThrow(/broken/);
  expect(lines("attempts")).toHaveLength(1);
});
