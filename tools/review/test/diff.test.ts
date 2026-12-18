import { expect, test } from "bun:test";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { compare } from "../diff";
import { run } from "../shots";

test("normalized RMSE accepts sub-threshold noise but names drift and fails closed", () => {
  const dir = mkdtempSync(`${tmpdir()}/diff-`);
  try {
    const baseline = `${dir}/baseline.png`;
    const shot = `${dir}/arrival.png`;
    run("magick", "-size", "10x10", "xc:black", baseline);
    expect(() => compare(shot, baseline, 0.002)).toThrow();
    run("magick", baseline, "-fill", "#010101", "-draw", "point 0,0", shot);
    expect(compare(shot, baseline, 0.002)).toBeCloseTo(1 / 2550, 6);
    run("magick", baseline, "-negate", shot);
    expect(() => compare(shot, baseline, 0.002)).toThrow(/arrival.*RMSE/);
  } finally {
    rmSync(dir, { recursive: true });
  }
});
