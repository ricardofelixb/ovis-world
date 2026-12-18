import { expect, test } from "bun:test";
import { assess } from "./soak";

test("reject short soaks, 10% growth in either process and sustained frame drift", () => {
  const samples = Array.from({ length: 31 }, (_, i) => ({ seconds: 60 * i, game: 100, companion: 200, median: 8, p95: 10 }));
  expect(assess(samples, 1800).pass).toBe(true);
  expect(assess(samples.slice(1), 1800).pass).toBe(false);
  for (const change of [{ game: 110 }, { companion: 220 }, { median: 9 }, { p95: 11 }]) {
    expect(assess(samples.map((s, i) => i > 15 ? { ...s, ...change } : s), 1800).pass).toBe(false);
  }
});
