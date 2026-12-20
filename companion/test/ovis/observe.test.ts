import { expect, test } from "bun:test";
import { startFakeOvis } from "../fake-ovis";
import { observePane } from "../../src/ovis/observe";

async function until(done: () => boolean, ms = 500) {
  const end = performance.now() + ms;
  while (!done() && performance.now() < end) await Bun.sleep(5);
  expect(done()).toBe(true);
}

const role = { type: "role", mode: "observe" } as const;
const attach = { type: "attach", pane_id: "p1", flow_control: "ack", compress: "zstd", cols: 120, rows: 36 } as const;
const ack = { type: "pty-ack", pane_id: "p1", stream_id: "1", offset: 19 } as const;
const detach = { type: "detach", pane_id: "p1" } as const;

async function setup(failParse = false) {
  const host = await startFakeOvis("night-shift", { manualRole: true, geometry: { cols: 200, rows: 50 } });
  const events: unknown[] = [];
  const stop = observePane({ url: host.url }, { machineId: "local", paneId: "p1" }, {
    geometry(cols, rows) { events.push([cols, rows]); },
    parse(data, replay) { if (failParse) throw Error(); events.push(replay ? [data, true] : data); },
    clear(message) { events.push(message); },
  });
  const allow = () => host.emit({ type: "role-ack", mode: "observe" });
  await until(() => host.log.frames.length > 0);
  return { ...host, events, stop, allow, async [Symbol.asyncDispose]() { stop(); await host.close(); } };
}

test("hc: each connection waits for its own observe ack and parses before returning credit", async () => {
  await using h = await setup();
  const frames = h.log.frames;
  for (let i = 0; i < 2; i++) {
    if (i) {
      h.drop(1012);
      await until(() => frames.length >= 4, 1800);
    }
    await Bun.sleep(25);
    expect(frames.slice(i * 3)).toEqual([role]);
    h.allow();
    await until(() => frames.length >= i * 3 + 3);
    expect(h.events.slice(-2)).toEqual([[200, 50], "Observatory ready\r\n"]);
    expect(frames.slice(i * 3)).toEqual([role, attach, ack]);
  }
  h.emit({ type: "pty-data", pane_id: "p1", data: "星" });
  await until(() => frames.length === 7);
  expect(frames.at(-1)).toEqual({ ...ack, offset: 22 });
  h.emit({ type: "pty-data", pane_id: "p1", data: "old", replay: true });
  await until(() => frames.length === 8);
  expect(h.events.at(-1)).toEqual(["old", true]);
  h.emit({ type: "pty-data", pane_id: "p1", data: "painted", paint: true });
  await until(() => frames.length === 9);
  expect(h.events.at(-1)).toEqual(["painted", true]);
  h.stop();
  await until(() => frames.length === 10);
  expect(frames.at(-1)).toEqual(detach);
});

test("decodes flushed replay blocks, plain echoes and a fresh stream before acknowledging bytes", async () => {
  await using h = await setup();
  h.allow();
  await until(() => h.log.frames.length === 3);
  // Two ZSTD_e_flush blocks, not independent zstd frames.
  const block = (stream_id: string, offset: number, zstd = "KLUv/QBYZAAAKGZpcnN0AQDsUIsW") =>
    h.emit({ type: "pty-data", pane_id: "p1", data: "", replay: true, zstd, flow: { stream_id, offset } });
  block("a", 500);
  h.emit({ type: "pty-data", pane_id: "p1", data: "星", flow: { stream_id: "a", offset: 503 } });
  block("a", 1103, "bAAAMHNlY29uZAEAT1KVIg==");
  block("b", 500);
  await until(() => h.events.length >= 6);
  expect(h.events.slice(-4)).toEqual([["first".repeat(100), true], "星", ["second".repeat(100), true], ["first".repeat(100), true]]);
  block("b", 1099, "bAAAMHNlY29uZAEAT1KVIg==");
  await until(() => h.log.frames.at(-1)?.type === "detach");
  expect(h.events.at(-1)).toBe("Terminal view unavailable");
  expect(h.log.frames.filter(f => f.type === "pty-ack").map(f => f.offset)).toEqual([19, 500, 503, 1103, 500]);
});

test("failed parsing detaches without granting any credit", async () => {
  await using h = await setup(true);
  h.allow();
  await until(() => h.log.frames.length >= 3);
  expect(h.log.frames).toEqual([role, attach, detach]);
  expect(h.events.at(-1)).toBe("Terminal view unavailable");
});

test("no role ack fails closed after three seconds, even on a late reply", async () => {
  await using h = await setup();
  await until(() => h.events.includes("Terminal view unavailable"), 3300);
  h.allow();
  await Bun.sleep(30);
  expect(h.log.frames).toEqual([role]);
});

for (const frame of [{ type: "error", code: "read_only", message: "Observer" },
  { type: "role-ack", mode: "interact" },
  { type: "pane-geometry", pane_id: "p1", cols: 80, rows: 40, windows_fit: true, fixed: false },
  { type: "pty-exit", pane_id: "p1", code: 0 },
  { type: "pane-exited", pane_id: "p1" },
  { type: "terminals-lost" }] as const) {
  test(`stop on ${frame.type}`, async () => {
    await using h = await setup();
    h.allow();
    await until(() => h.log.frames.length === 3);
    h.emit(frame);
    await until(() => h.log.frames.length === 4);
    expect(h.log.frames).toEqual([role, attach, ack, detach]);
    expect(h.events.at(-1)).toBe(frame.type.includes("exit") || frame.type === "terminals-lost" ? "Terminal closed" : "Terminal view unavailable");
  });
}

test("one slow-consumer reopen after a second, no retry loop", async () => {
  await using h = await setup();
  h.allow();
  await until(() => h.log.frames.length === 3);
  const start = performance.now();
  h.drop(4008);
  await until(() => h.log.frames.length >= 4, 1600);
  expect(performance.now() - start).toBeGreaterThanOrEqual(995);
  expect(h.log.frames).toEqual([role, attach, ack, role]);
  h.allow();
  await until(() => h.log.frames.length === 6);
  h.drop(4008);
  await until(() => h.events.includes("Terminal too busy to show"));
  await Bun.sleep(1100);
  expect(h.log.frames).toEqual([role, attach, ack, role, attach, ack]);
});

test("no interaction API at the observer boundary", async () => {
  const source = await Bun.file(new URL("../../src/ovis/observe.ts", import.meta.url)).text();
  expect(source.replaceAll('"terminals-lost"', '')).not.toMatch(/terminals|\b(input|keys|resize|interrupt|watch|keep_size)\b/);
});
