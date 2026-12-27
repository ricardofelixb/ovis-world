import { expect, test } from "bun:test";
import { summarize } from "./vr-session";
import { fixture } from "./vr-test-fixture";

// These records exercise the contract; no assertion claims the fixture was measured.
test("counts one fresh stereo frame per observed slot and reports all phases", () => {
  const { run, trace } = fixture();
  trace.slots[10][3].push([0, 10], [1, 10]);
  const summary = summarize(run, trace);
  expect(summary.delivery).toBe("pass");
  expect(summary.fresh).toBe(54000);
  expect(summary.duplicateStreams).toBe(2);
  expect(summary.phases.map(p => p.fresh)).toEqual([10800, 10800, 16200, 16200]);
  expect(summary.phases[0].worstSecondFresh).toBe(90);
  expect(summary.phases[0].intervalMs?.p99).toBeCloseTo(1000 / 90);
  expect(summary.refreshDriftPpm).toBe(0);
});

test("separates measured delivery failures from missing observations", () => {
  const { run, trace } = fixture();
  trace.slots[1][2] = "repeat";
  trace.slots[2][2] = "reprojected";
  trace.slots[3] = [3, trace.slots[3][1], "missed", []];
  trace.slots[4][3] = [[0, 4], [0, 4]];
  trace.slots[5][3] = [[0, 0], [1, 0]];
  trace.slots[6][3] = [[0, 6], [1, 7]];
  let summary = summarize(run, trace);
  expect(summary.delivery).toBe("failed");
  expect(summary.phases[0]).toMatchObject({ fresh: 10794, repeats: 2, reprojected: 1, missed: 1, incomplete: 2, unknown: 0 });
  expect(summary.phases[0].worstSecondFresh).toBe(84);
  trace.slots.splice(7, 1);
  summary = summarize(run, trace);
  expect(summary.delivery).toBe("failed");
  expect(summary.phases[0].unknown).toBe(1);
});

test("does not promote unknown, predicted or synthetic timing", () => {
  const { run, trace } = fixture();
  expect(summarize(run).delivery).toBe("unverified");
  expect(summarize(run, { ...trace, slots: trace.slots.slice(0, -1) }).delivery).toBe("unverified");
  expect(summarize(run, { ...trace, source: "synthetic" }).delivery).toBe("unverified");
  const predicted = { ...trace, source: "wivrn-feedback", timing: "predicted", slots: [[0, 0, "unknown", [[0, 0]]]] };
  expect(summarize(run, predicted)).toMatchObject({ delivery: "unverified", fresh: 0, proxyObservations: 1 });
  expect(() => summarize(run, { ...trace, timing: "predicted" })).toThrow();
});

test("rejects duplicated slots, conflicting stream rows, mixed runs and private extra fields", () => {
  const { run, trace } = fixture();
  expect(() => summarize(run, { ...trace, slots: [trace.slots[0], trace.slots[0]] })).toThrow();
  expect(() => summarize(run, { ...trace, slots: [[0, 0, "new", [[0, 0], [0, 1]]]] })).toThrow();
  expect(() => summarize(run, { ...trace, runId: "abcd02e0-500d-4cc3-9d7a-110f4deb9232" })).toThrow();
  expect(() => summarize(run, { ...trace, ssid: "private" })).toThrow();
  expect(() => summarize(run, { ...trace, captureVersion: "/home/operator/raw.log" })).toThrow();
});

test("uses the requested window for short diagnostics without qualifying them for approval", () => {
  const { run, trace } = fixture();
  const diagnostic = { ...run, minutes: 1, elapsedMs: 60001, phaseMs: [0, 12000, 24000, 42000] };
  const capture = { ...trace, endNs: 60e9, slots: trace.slots.slice(0, 5400) };
  const summary = summarize(diagnostic, capture);
  expect(summary).toMatchObject({ delivery: "failed", fresh: 5400, headsetElapsedMs: 60000, refreshDriftPpm: 0 });
  expect(summary.phases.map(p => [p.fromSlot, p.toSlot, p.fresh, p.worstSecondFresh, p.unknown, p.cadenceViolations])).toEqual([
    [0, 1080, 1080, 90, 0, 0],
    [1080, 2160, 1080, 90, 0, 0],
    [2160, 3780, 1620, 90, 0, 0],
    [3780, 5400, 1620, 90, 0, 0],
  ]);
  expect(() => summarize(diagnostic, { ...capture, slots: [[5400, 59e9, "new", [[0, 5400], [1, 5400]]]] })).toThrow();
});

test("checks refresh, phase timing, duration, transport, drift and interruption", () => {
  const { run, trace } = fixture();
  const slower = trace.slots.slice(0, 43200).map(([slot, , outcome, streams]) => [slot, Math.round(slot * 1e9 / 72), outcome, streams]);
  expect(summarize(run, { ...trace, refreshHz: 72, slots: slower }).delivery).toBe("failed");
  expect(summarize(run, { ...trace, interrupted: true }).delivery).toBe("failed");
  expect(summarize(run, { ...trace, transport: "wired" }).delivery).toBe("failed");
  expect(summarize({ ...run, status: "interrupted" }, trace).delivery).toBe("failed");
  expect(summarize({ ...run, elapsedMs: 599999 }, trace).delivery).toBe("failed");
  expect(summarize({ ...run, phaseMs: [0, 120000, 240000, 410000] }, trace).delivery).toBe("failed");
  expect(summarize(run, { ...trace, endNs: 601e9 }).delivery).toBe("failed");
  const drifted = trace.slots.map(([slot, ns, outcome, streams]) => [slot, Math.round(ns * 1.00001), outcome, streams]);
  expect(summarize(run, { ...trace, slots: drifted, endNs: 600.006e9 }).refreshDriftPpm).toBeCloseTo(-10);
});
