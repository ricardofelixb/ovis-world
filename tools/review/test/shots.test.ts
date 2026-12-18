import { expect, test } from "bun:test";
import { suite } from "../shots";

test("review suites resolve to fixed, fixture-only shots with unique output names", () => {
  for (const name of ["harness", "night", "day", "dusk", "rain", "close-ups", "legibility"]) {
    const shots = suite(name);
    expect(shots.length).toBeGreaterThan(0);
    expect(new Set(shots.map(s => s.id)).size).toBe(shots.length);
    for (const shot of shots) {
      expect(shot.camera).toMatch(/^shot_\w+$/);
      expect(shot.fixture).toMatch(/^(desk|empty)$/);
      expect(shot.time).toBeWithin(0, 24);
      expect(shot.weather).toBeTruthy();
      expect(shot.seed).toBeInteger();
      expect(shot.resolution).toMatch(/^\d+x\d+$/);
      expect(shot.preset).toBe("high");
      expect(shot.rmse).toBe(0.002);
    }
  }
  expect(suite("night", "testbench", "low")[0]).toMatchObject({graybox: true, preset: "low"});
  expect(() => suite("night", "meridian", "invalid")).toThrow();
  expect(() => suite("../unknown")).toThrow();
});
