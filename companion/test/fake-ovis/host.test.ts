import { expect, test } from "bun:test";
import { startFakeOvis } from "./index";

async function open(url: string) {
  const ws = new WebSocket(url.replace(/^http/, "ws") + "/ws");
  const frames = new ReadableStream({
    start(controller) {
      ws.onmessage = event => controller.enqueue(JSON.parse(event.data));
      ws.onclose = () => controller.close();
    },
  }).getReader();
  const next = async () => (await frames.read()).value;
  const features = await next();
  expect(await next()).toMatchObject({ type: "snapshot" });
  return { ws, features, next, send: (frame: unknown) => ws.send(JSON.stringify(frame)) };
}

test("each ten-minute timeline produces the same wire log twice without sleeping", async () => {
  async function replay(name: string) {
    const host = await startFakeOvis(name);
    try {
      const { features } = await open(host.url);
      expect(features.features.includes("watch")).toBe(name === "reconnect");
      expect((await fetch(host.url + "/api/machines")).ok).toBeTrue();
      host.advance(600_000);
      return host.log;
    } finally {
      await host.close();
    }
  }
  for (const name of ["night-shift", "reconnect", "runtime-move", "session-switch", "unconfirmed-identity", "send-errors", "prompt-card"]) {
    expect(await replay(name)).toEqual(await replay(name));
  }
}, 5000);

test("prompt notifications match the card, voice streams and seen stays forbidden", async () => {
  const host = await startFakeOvis("prompt-card");
  const post = (path: string) => fetch(host.url + path, { method: "POST" });
  const prompt = async () => (await fetch(host.url + "/api/pane/prompt?pane_id=p1")).json();
  try {
    const { send, next } = await open(host.url);
    send({ type: "prompt-watch", pane_id: "p1", enabled: true });
    send({ type: "ping", id: 1 });
    await next();
    expect(await prompt()).toEqual({ prompt: null });
    host.advance(100);
    expect(await next()).toMatchObject({ type: "prompt-changed", pane_id: "p1" });
    expect(await prompt()).toMatchObject({ prompt: { kind: "question", options: [{ label: "Orion" }] } });
    host.advance(100);
    expect(await prompt()).toEqual({ prompt: null });
    const transcript = await post("/api/voice/transcribe");
    expect(transcript.headers.get("content-type")).toContain("ndjson");
    expect((await transcript.text()).trim().split("\n").map(line => JSON.parse(line).type)).toEqual(["delta", "done"]);
    expect((await post("/api/seen")).status).toBe(403);
    expect(host.log.requests).toContain("POST /api/seen");
  } finally {
    await host.close();
  }
});

test("observers adopt existing geometry, ACK only their stream and detach", async () => {
  const pane_id = "p1";
  const data = "🌟".repeat(150000);
  const burst = { type: "pty-data", pane_id, data } as const;
  const host = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ pane: pane_id, conversation: "orbit", status: "working" }] },
    { at_ms: 1, emit: burst }, { at_ms: 2, emit: burst }, { at_ms: 3, emit: burst },
    { at_ms: 4, emit: burst }, { at_ms: 5, emit: burst },
  ] });
  try {
    const { ws, send, next } = await open(host.url);
    send({ type: "role", mode: "observe" });
    expect(await next()).toEqual({ type: "role-ack", mode: "observe" });
    const attach = { type: "attach", pane_id, cols: 30, rows: 10, flow_control: "ack" };
    send(attach);
    expect(await next()).toMatchObject({ type: "pane-geometry", cols: 80, rows: 24 });
    const first = await next();
    expect(first.flow.offset).toBe(Buffer.byteLength(first.data));
    expect(await next()).toMatchObject({ type: "input-ready", pane_id });
    for (const type of ["resize", "release-size", "keys", "input", "insert"]) {
      send({ type, pane_id, cols: 1, rows: 2, keys: ["Enter"], text: "no" });
      expect(await next()).toMatchObject({ type: "error", code: "read_only" });
    }
    host.advance(1);
    const { flow } = await next();
    expect(flow.offset).toBe(600000 + first.flow.offset);
    send({ type: "pty-ack", pane_id, ...flow });
    send({ type: "ping", id: 1 });
    expect(await next()).toMatchObject({ type: "pong" });
    host.advance(1);
    expect((await next()).flow.offset).toBe(600000 + flow.offset);
    send({ type: "detach", pane_id });
    send({ type: "ping", id: 2 });
    expect(await next()).toMatchObject({ type: "pong" });
    host.advance(1);
    send(attach);
    expect(await next()).toMatchObject({ type: "pane-geometry", cols: 80, rows: 24 });
    expect((await next()).flow.stream_id).not.toBe(flow.stream_id);
    expect(await next()).toMatchObject({ type: "input-ready", pane_id });
    host.advance(1);
    await next();
    send({ type: "pty-ack", pane_id, ...flow });
    send({ type: "ping", id: 3 });
    expect(await next()).toMatchObject({ type: "pong" });
    const closed = new Promise<number>(resolve => ws.onclose = event => resolve(event.code));
    host.advance(1);
    expect(await closed).toBe(4008);
  } finally {
    await host.close();
  }
});

test("interact connections resize non-fixed panes, restore on release-size, and leave fixed panes unchanged", async () => {
  const pane_id = "p1";
  const scenario = { runtime: "hc" as const, steps: [{ at_ms: 0, roster: [{ pane: pane_id, conversation: "orbit", status: "idle" as const }] }] };
  const host = await startFakeOvis(scenario, { geometry: { cols: 80, rows: 24 } });
  try {
    const { send, next } = await open(host.url);
    send({ type: "role", mode: "interact" });
    expect(await next()).toEqual({ type: "role-ack", mode: "interact" });
    send({ type: "attach", pane_id, cols: 80, rows: 24, keep_size: true, flow_control: "ack" });
    expect(await next()).toMatchObject({ type: "pane-geometry", pane_id, cols: 80, rows: 24 });
    await next(); // pty-data
    expect(await next()).toMatchObject({ type: "input-ready", pane_id });
    send({ type: "resize", pane_id, cols: 132, rows: 42 });
    expect(await next()).toMatchObject({ type: "pane-geometry", pane_id, cols: 132, rows: 42 });
    send({ type: "release-size", pane_id });
    expect(await next()).toMatchObject({ type: "pane-geometry", pane_id, cols: 80, rows: 24 });
  } finally {
    await host.close();
  }

  const fixedHost = await startFakeOvis(scenario, { geometry: { cols: 90, rows: 30, fixed: true } });
  try {
    const { send, next } = await open(fixedHost.url);
    send({ type: "role", mode: "interact" });
    expect(await next()).toEqual({ type: "role-ack", mode: "interact" });
    send({ type: "attach", pane_id, cols: 90, rows: 30, keep_size: true, flow_control: "ack" });
    expect(await next()).toMatchObject({ type: "pane-geometry", pane_id, cols: 90, rows: 30, fixed: true });
    await next(); // pty-data
    expect(await next()).toMatchObject({ type: "input-ready", pane_id });
    send({ type: "resize", pane_id, cols: 132, rows: 42 });
    send({ type: "release-size", pane_id });
    send({ type: "ping", id: 7 });
    expect(await next()).toEqual({ type: "pong", id: 7 });
  } finally {
    await fixedHost.close();
  }
});

test("the host has no speech route, and a test in which World asks for one fails", async () => {
  const host = await startFakeOvis("night-shift");
  for (const method of ["GET", "POST"]) expect((await fetch(host.url + "/api/speech", { method })).status).toBe(404);
  await expect(host.close()).rejects.toThrow("speech");
});
