import { expect, test } from "bun:test";
import { checkFrames, type Trace } from "./frames";

const observer = [
  { type: "role", mode: "observe" }, { type: "role-ack", mode: "observe" },
  { type: "attach", pane_id: "p1", cols: 80, rows: 24, flow_control: "ack", compress: "zstd" },
] as const;
// A deliberate sit attaches once, at its own size, on the warm socket's interact grant.
const direct = [
  observer[0], observer[1], { type: "role", mode: "interact" }, { type: "role-ack", mode: "interact" },
  { ...observer[2], cols: 160, rows: 48 }, { type: "input-ready", pane_id: "p1" },
] as const;
const detach = { type: "detach", pane_id: "p1" } as const;
const key = { type: "input", pane_id: "p1", id: 1, text: "v" } as const;
const trace = (frames: readonly Trace["frame"][]) => frames.map(frame => ({ socket: "a", frame }));

test("a new attachment cannot borrow another socket's role acknowledgement", () => {
  expect(() => checkFrames(trace(observer), false)).not.toThrow();
  const other = trace(observer);
  other[1]!.socket = "b";
  expect(() => checkFrames(other, false)).toThrow();
  expect(() => checkFrames(trace(direct), false)).toThrow();
});

test("a warm socket reattaches without a new role, but an attach never outruns a pending role", () => {
  const other = { ...observer[2], pane_id: "p2" } as const;
  expect(() => checkFrames(trace([...observer, detach, other, detach, observer[2]]), false)).not.toThrow();
  expect(() => checkFrames(trace([observer[0], { ...observer[2], compress: undefined }]), false)).toThrow();
  // The late observe ack answers the first request; the sit's interact request is still pending.
  expect(() => checkFrames(trace([observer[0], direct[2], observer[1], direct[4]]), true)).toThrow();
  expect(() => checkFrames(trace([observer[0], direct[2], observer[1], direct[3], direct[4]]), true)).not.toThrow();
});

test("only a deliberate, ready grant may write or resize its own pane", () => {
  expect(() => checkFrames(trace([...direct, key]), true)).not.toThrow();
  const resize = { type: "resize", pane_id: "p1", cols: 120, rows: 40 } as const;
  const release = { type: "release-size", pane_id: "p1" } as const;
  expect(() => checkFrames(trace([...direct, resize, release, observer[0]]), true)).not.toThrow();
  for (const frame of [key, resize, release, { ...key, pane_id: "p2" }, { ...key, stop: true },
    { type: "take-over", pane_id: "p1" }, { type: "submit", pane_id: "p1", text: "", payload: "", id: 1 }] as const) {
    expect(() => checkFrames(trace([...observer, frame]), false)).toThrow();
  }
  for (const frame of [{ ...key, pane_id: "p2" }, { ...key, stop: true }, { type: "take-over", pane_id: "p1" },
    { ...resize, pane_id: "p2" }, { ...resize, cols: 0 }, { ...release, pane_id: "p2" },
    { type: "submit", pane_id: "p1", text: "", payload: "", id: 1 }] as const) {
    expect(() => checkFrames(trace([...direct, frame]), true)).toThrow();
  }
  expect(() => checkFrames(trace([...direct.slice(0, 4), { ...direct[4], pane_id: "p2" }]), true)).toThrow();
  expect(() => checkFrames(trace([...direct.slice(0, 4), key]), true)).toThrow();
  expect(() => checkFrames(trace([...direct.slice(0, -1), key]), true)).toThrow();
  expect(() => checkFrames(trace([...direct.slice(0, -1), resize]), true)).toThrow();
  // An observer's pane plus a belated input-ready is not an interact attach.
  expect(() => checkFrames(trace([...observer, direct[5], key]), true)).toThrow();
  // Nor is a stale input-ready from the attachment it just left.
  expect(() => checkFrames(trace([...direct, detach, direct[5], key]), true)).toThrow();
  expect(() => checkFrames(trace([...direct, observer[0], key]), true)).toThrow();
  expect(() => checkFrames(trace([...direct, observer[0], resize]), true)).toThrow();
  expect(() => checkFrames(trace([...direct, observer[0], release]), true)).toThrow();
  expect(() => checkFrames(trace([...direct, { type: "session-changed" }, key]), true)).not.toThrow();
  expect(() => checkFrames(trace([...direct, { type: "pane-moved", from: "p2", to: "p3" }, key]), true)).not.toThrow();
  expect(() => checkFrames(trace([...direct, { type: "pane-moved", from: "p1", to: "p2" }, key]), true)).toThrow();
});
