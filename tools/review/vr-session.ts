import assert from "node:assert/strict";
import { writeFileSync } from "node:fs";
import { captureSeconds, evidenceFile, jsonFile, phaseStarts, readRun, readTrace, runDirectory, type Run, type Slot, type Trace } from "./vr-evidence";

function percentiles(samples: number[]) {
  if (!samples.length) return null;
  const sorted = samples.toSorted((a, b) => a - b);
  const at = (fraction: number) => sorted[Math.ceil(sorted.length * fraction) - 1];
  return { p50: at(0.5), p95: at(0.95), p99: at(0.99) };
}

function measure(trace: Trace, durationSeconds: number) {
  const { refreshHz, slots, endNs } = trace;
  const expected = refreshHz * durationSeconds;
  const boundaries = phaseStarts.map(fraction => Math.round(expected * fraction));
  boundaries.push(expected);
  const periodNs = endNs / expected;
  let peakFrame = -1;
  let previousFresh: number | undefined;
  let cursor = 0;
  function classify([, , outcome, rows]: Slot) {
    const frame = rows[0]?.[1];
    const streams = new Set(rows.map(row => row[0]));
    if (outcome !== "new") return outcome === "repeat" ? "repeats" : outcome;
    if (frame === undefined || streams.size !== trace.streams.length || rows.some(row => row[1] !== frame)) return "incomplete";
    if (frame <= peakFrame) return "repeats";
    peakFrame = frame;
    return "fresh";
  }
  const phases = phaseStarts.map((_, phase) => {
    const from = boundaries[phase];
    const to = boundaries[phase + 1];
    const counts = { fresh: 0, repeats: 0, missed: 0, reprojected: 0, incomplete: 0, unknown: 0,
      duplicateStreams: 0, cadenceViolations: 0 };
    const seconds = Array<number>((to - from) / refreshHz).fill(0);
    const intervals: number[] = [];
    for (let index = from; index < to; index++) {
      const slot = slots[cursor];
      if (slot?.[0] !== index) { counts.unknown++; continue; }
      cursor++;
      const [, ns, , rows] = slot;
      const outcome = classify(slot);
      counts[outcome]++;
      counts.duplicateStreams += rows.length - new Set(rows.map(row => row[0])).size;
      if (Math.abs(ns - index * periodNs) >= periodNs / 2) counts.cadenceViolations++;
      if (outcome !== "fresh") continue;
      seconds[Math.floor((index - from) / refreshHz)]++;
      if (previousFresh !== undefined) intervals.push((ns - previousFresh) / 1e6);
      previousFresh = ns;
    }
    const worstSecondFresh = Math.min(...seconds);
    return { fromSlot: from, toSlot: to, ...counts, worstSecondFresh, intervalMs: percentiles(intervals) };
  });
  return { phases, headsetElapsedMs: endNs / 1e6, refreshDriftPpm: (durationSeconds * 1e9 / endNs - 1) * 1e6 };
}

function hostRouteComplete(run: Run) {
  return run.path === "vr-arrival" && run.minutes === 10 && run.status === "complete" &&
    run.elapsedMs >= 600000 && run.elapsedMs <= 601000 && run.phaseMs.length === phaseStarts.length &&
    run.phaseMs.every((ms, i) => ms >= phaseStarts[i] * 600000 - 5 && ms <= phaseStarts[i] * 600000 + 1000);
}

function analyze(run: Run, trace?: Trace) {
  const { slots, appFrameMs, ...setup } = trace ?? {};
  const measurements = trace?.timing === "actual" ? measure(trace, captureSeconds(run)) : null;
  const phases = measurements?.phases ?? [];
  const fresh = phases.reduce((total, phase) => total + phase.fresh, 0);
  const duplicateStreams = phases.reduce((total, phase) => total + phase.duplicateStreams, 0);
  const proxyObservations = trace?.timing === "predicted" ? slots?.length ?? 0 : 0;
  const failed = measurements && phases.some(p => p.repeats || p.reprojected || p.missed || p.incomplete || p.cadenceViolations);
  let delivery: "unverified" | "failed" | "pass" = "unverified";
  if (trace?.source === "headset-present" && measurements) {
    if (!hostRouteComplete(run) || trace.interrupted || trace.headset !== "quest-3" || trace.transport === "wired" ||
      trace.refreshHz !== 90 || Math.abs(measurements.refreshDriftPpm) > 1000 || failed) delivery = "failed";
    else if (fresh === 54000 && trace.transport === "wifi" && run.clean) delivery = "pass";
  }
  return { schema: 1, run, delivery, setup: trace ? setup : null, fresh, duplicateStreams, proxyObservations, phases,
    headsetElapsedMs: measurements?.headsetElapsedMs ?? null, refreshDriftPpm: measurements?.refreshDriftPpm ?? null,
    appFrameMs: appFrameMs ? percentiles(appFrameMs) : null };
}

export function summarize(runRecord: unknown, traceRecord?: unknown) {
  const run = readRun(runRecord);
  return analyze(run, traceRecord === undefined ? undefined : readTrace(traceRecord, run));
}

if (import.meta.main) {
  try {
    const [, , directory, input] = process.argv;
    assert(directory && process.argv.length <= 4, "Usage: bun tools/review/vr-session.ts <run-directory> [sanitized-trace.json]");
    const dir = runDirectory(directory);
    const run = readRun(jsonFile(evidenceFile(`${dir}/run.json`), 4096));
    const trace = input === undefined ? undefined : readTrace(jsonFile(input), run);
    const summary = analyze(run, trace);
    if (trace) {
      const options = { flag: "wx", mode: 0o600 } as const;
      writeFileSync(`${dir}/trace.json`, JSON.stringify(trace) + "\n", options);
      writeFileSync(`${dir}/summary.json`, JSON.stringify(summary, null, 2) + "\n", options);
    }
    console.log(JSON.stringify(summary, null, 2));
  } catch (error) {
    console.error(error instanceof Error ? error.message : "VR evidence import failed.");
    process.exitCode = 1;
  }
}
