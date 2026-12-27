import type { Run, Slot, Trace } from "./vr-evidence";

// In-memory test data only. The actual source label exercises the acceptance branch.
export function fixture() {
  const run: Run = { runId: "d94202e0-500d-4cc3-9d7a-110f4deb9232", build: "a".repeat(40), clean: true,
    path: "vr-arrival", minutes: 10, status: "complete", elapsedMs: 600001, phaseMs: [0, 120000, 240000, 420000] };
  const slots: Slot[] = Array.from({ length: 54000 }, (_, slot) =>
    [slot, Math.round(slot * 1e9 / 90), "new", [[0, slot], [1, slot]]]);
  const trace: Trace = { schema: 1, runId: run.runId, build: run.build, source: "headset-present", timing: "actual",
    captureVersion: "fixture-1", interrupted: false, headset: "quest-3", transport: "wifi", refreshHz: 90,
    runtimeVersion: "v1", clientVersion: "v1", gpu: "test-gpu", driver: "test-driver", encoder: "test-encoder",
    codec: "h265", bitrateMbps: 50, eyeWidth: 1600, eyeHeight: 1600, linkMbps: 800, accessPoint: "ap-1",
    endNs: 600e9, streams: [0, 1], slots };
  return { run, trace };
}
