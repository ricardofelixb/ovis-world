import { afterEach, beforeEach, expect, test } from "bun:test";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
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

function expectStopped(count: number) {
  expect(lines("attempts")).toHaveLength(2);
  expect(lines("stopped")).toHaveLength(count);
  for (const pid of lines("pids").join(" ").split(" ")) {
    expect(() => process.kill(Number(pid), 0)).toThrow(/ESRCH/);
  }
  for (const folder of lines("folders")) expect(existsSync(folder)).toBeFalse();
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
