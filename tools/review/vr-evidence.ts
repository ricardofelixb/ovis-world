import assert from "node:assert/strict";
import { readFileSync, realpathSync, statSync } from "node:fs";
import { resolve } from "node:path";

export const runRoot = "review/out/vr";
export const runName = /^[a-z0-9][a-z0-9-]{0,39}$/;
export const phaseStarts = [0, 0.2, 0.4, 0.7];
const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
const commit = /^(?:[a-f0-9]{40}|[a-f0-9]{64})$/;
const token = /^[a-zA-Z0-9][a-zA-Z0-9._+-]{0,47}$/;

export type Run = { runId: string; build: string; clean: boolean; path: "vr-desk" | "vr-arrival";
  minutes: number | null; status: "not-ready" | "interrupted" | "complete"; elapsedMs: number; phaseMs: number[] };
export type Slot = [number, number, "new" | "repeat" | "reprojected" | "missed" | "unknown", [number, number][]];
export type Trace = { schema: 1; runId: string; build: string; source: "headset-present" | "wivrn-feedback" | "synthetic";
  timing: "actual" | "predicted"; captureVersion: string; headset: "quest-3" | "other";
  transport: "wifi" | "wired" | "unknown"; interrupted: boolean; refreshHz: number; runtimeVersion: string;
  clientVersion: string; gpu: string; driver: string; encoder: string; codec: string; bitrateMbps: number;
  eyeWidth: number; eyeHeight: number; linkMbps: number; accessPoint: string; endNs: number;
  streams: number[]; slots: Slot[]; appFrameMs?: number[] };

export function mapping(value: unknown): asserts value is Record<string, unknown> {
  assert(value && typeof value === "object" && !Array.isArray(value), "Expected a mapping.");
}

function matches(value: unknown, pattern: RegExp) {
  return typeof value === "string" && pattern.test(value);
}

function integer(value: unknown, min = 0, max = Number.MAX_SAFE_INTEGER): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= min && value <= max;
}

function positive(value: unknown, max: number) {
  return typeof value === "number" && value > 0 && value <= max;
}

function fields(value: unknown, required: string, optional: string[] = []): asserts value is Record<string, unknown> {
  mapping(value);
  const keys = required.split(" ");
  assert(keys.every(k => Object.hasOwn(value, k)) && Object.keys(value).every(k => keys.includes(k) || optional.includes(k)),
    "Unexpected or missing evidence fields.");
}

export function readRun(value: unknown): Run {
  fields(value, "runId build clean path minutes status elapsedMs phaseMs");
  assert(matches(value.runId, uuid) && matches(value.build, commit) && typeof value.clean === "boolean", "Invalid run identity.");
  assert((value.path === "vr-desk" && value.minutes === null) || (value.path === "vr-arrival" && integer(value.minutes, 1, 10)),
    "Invalid run path or duration.");
  const { phaseMs, elapsedMs, status } = value;
  assert(integer(elapsedMs) && Array.isArray(phaseMs) && phaseMs.length <= phaseStarts.length &&
    phaseMs.every((ms, i) => integer(ms, 0, elapsedMs) && (i === 0 || ms >= phaseMs[i - 1])) &&
    (status === "complete" || status === "interrupted" || status === "not-ready"), "Invalid run timing or status.");
  return value as Run;
}

export function captureSeconds(run: Run) {
  return (run.minutes ?? 10) * 60;
}

function validateSlots(trace: Trace, durationSeconds: number) {
  const { endNs, streams, slots, timing } = trace;
  const limit = trace.refreshHz * durationSeconds;
  assert(Array.isArray(slots) && slots.length <= limit, "Invalid slot count.");
  let lastSlot = -1;
  let lastNs = -1;
  for (const slot of slots) {
    assert(Array.isArray(slot) && slot.length === 4, "Invalid slot tuple.");
    const [index, ns, kind, rows] = slot;
    assert(integer(index, lastSlot + 1, limit - 1) && integer(ns, lastNs + 1, endNs - 1), "Slots must have increasing indices and times.");
    assert(timing === "predicted" ? kind === "unknown" : ["new", "repeat", "reprojected", "missed"].includes(kind), "Invalid slot outcome.");
    assert(Array.isArray(rows) && rows.length <= 256 && (kind !== "missed" || rows.length === 0), "Invalid stream rows.");
    const seen = new Map<number, number>();
    for (const row of rows) {
      assert(Array.isArray(row) && row.length === 2 && streams.includes(row[0]) && integer(row[1]), "Invalid stream row.");
      assert(!seen.has(row[0]) || seen.get(row[0]) === row[1], "Conflicting frame IDs for one stream in a slot.");
      seen.set(row[0], row[1]);
    }
    lastSlot = index;
    lastNs = ns;
  }
}

export function readTrace(value: unknown, run: Run): Trace {
  fields(value, "schema runId build source timing captureVersion headset transport interrupted refreshHz runtimeVersion clientVersion gpu driver encoder codec bitrateMbps eyeWidth eyeHeight linkMbps accessPoint endNs streams slots", ["appFrameMs"]);
  const { source, timing, interrupted, headset, transport, endNs, streams, appFrameMs } = value;
  assert(value.schema === 1 && value.runId === run.runId && value.build === run.build, "Trace belongs to another run or build.");
  assert((source === "headset-present" && timing === "actual") || (source === "wivrn-feedback" && timing === "predicted") ||
    (source === "synthetic" && (timing === "actual" || timing === "predicted")), "Invalid source and timing combination.");
  assert(typeof interrupted === "boolean" && (headset === "quest-3" || headset === "other") &&
    (transport === "wifi" || transport === "wired" || transport === "unknown"), "Invalid capture setup.");
  assert(["captureVersion", "runtimeVersion", "clientVersion", "gpu", "driver", "encoder", "codec"].every(k => matches(value[k], token)) &&
    matches(value.accessPoint, /^ap-[0-9]{1,3}$|^unknown$/), "Use only sanitized setup labels.");
  assert(integer(value.refreshHz, 1, 240) && positive(value.bitrateMbps, 10000) && positive(value.linkMbps, 100000) &&
    integer(value.eyeWidth, 1, 16384) && integer(value.eyeHeight, 1, 16384) && integer(endNs, 1, 660e9), "Invalid setup measurements.");
  assert(Array.isArray(streams) && streams.length >= 1 && streams.length <= 32 && new Set(streams).size === streams.length &&
    streams.every(stream => integer(stream, 0, 255)), "Invalid expected stream list.");
  assert(appFrameMs === undefined || (Array.isArray(appFrameMs) && appFrameMs.length <= 300000 &&
    appFrameMs.every(ms => positive(ms, 600000))), "Invalid app frame times.");
  const trace = value as Trace;
  validateSlots(trace, captureSeconds(run));
  return trace;
}

export function runDirectory(path: string) {
  assert(path.startsWith(`${runRoot}/`) && runName.test(path.slice(runRoot.length + 1)), "Use a repository-relative VR run directory.");
  assert(realpathSync(path) === resolve(path) && statSync(path).isDirectory() &&
    (statSync(path).mode & 0o077) === 0, "Use a private VR run directory, without symlinks.");
  return path;
}

export function evidenceFile(path: string) {
  assert(realpathSync(path) === resolve(path), "Run evidence cannot use symlinks.");
  return path;
}

export function jsonFile(path: string, maxBytes = 24 * 1024 * 1024): unknown {
  try {
    const info = statSync(path);
    assert(info.isFile() && info.size <= maxBytes);
    return JSON.parse(readFileSync(path, "utf8"));
  } catch {
    throw new Error("Could not read bounded JSON evidence. Check the input file and schema.");
  }
}
