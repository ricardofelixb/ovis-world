import { expect, test } from "bun:test";
import { createHttpTransport, isOvisError, type OvisTransport } from "@ovis/sdk/core";
import type { OvisWebSocketLike } from "@ovis/sdk/transport";
import { prepareSubmit } from "../../src/ovis/submit";
import { startFakeOvis } from "../fake-ovis";

function fakeSocketTransport() {
  const sockets: Array<{
    path: string;
    sent: Record<string, unknown>[];
    closed: boolean;
    emit(frame: Record<string, unknown>): void;
    drop(code?: number): void;
  }> = [];
  const transport: OvisTransport = {
    async fetch() { throw new Error("unexpected fetch"); },
    openSocket(path: string): OvisWebSocketLike {
      const sent: Record<string, unknown>[] = [];
      let closed = false;
      const ws: OvisWebSocketLike = {
        CONNECTING: 0, OPEN: 1, CLOSING: 2, CLOSED: 3,
        readyState: 1,
        onopen: null, onmessage: null, onclose: null, onerror: null,
        send(data) { sent.push(JSON.parse(String(data))); },
        close(code = 1000, reason = "") {
          if (closed) return;
          closed = true;
          (ws as { readyState: number }).readyState = 3;
          ws.onclose?.({ code, reason });
        },
      };
      const entry = {
        path, sent,
        get closed() { return closed; },
        emit(frame: Record<string, unknown>) { ws.onmessage?.({ data: JSON.stringify(frame) }); },
        drop(code = 1006) {
          if (closed) return;
          closed = true;
          (ws as { readyState: number }).readyState = 3;
          ws.onclose?.({ code, reason: "dropped" });
        },
      };
      sockets.push(entry);
      return ws;
    },
  };
  return { transport, sockets };
}

const fullFeatures = ["submit", "input-ready", "agent-only", "session-target"];

test("prepareSubmit pre-opens WS, overlaps attach before send, and submits immediately on send", async () => {
  const { transport, sockets } = fakeSocketTransport();
  const submitter = prepareSubmit(transport, "local", "p1", { machineId: "local", paneId: "p1", binding: "codex:1" });
  expect(sockets).toHaveLength(1);
  expect(sockets[0]!.sent).toBeEmpty();

  sockets[0]!.emit({ type: "features", features: fullFeatures });
  expect(sockets[0]!.sent).toBeEmpty();

  submitter.attach();
  expect(sockets[0]!.sent).toEqual([{ type: "attach", pane_id: "p1", cols: 80, rows: 24, keep_size: true }]);
  sockets[0]!.emit({ type: "input-ready", pane_id: "p1" });

  const sending = submitter.send("Hello world");
  expect(sockets[0]!.sent).toHaveLength(2);
  expect(sockets[0]!.sent[1]).toMatchObject({
    type: "submit", id: 1, pane_id: "p1", text: "Hello world", delivery: "immediate", agent_only: true, expected_target: "codex:1",
  });

  sockets[0]!.emit({ type: "submit-result", id: 1, pane_id: "p1", ok: true, typed_now: true });
  expect(await sending).toEqual({ ok: true, typed_now: true });
  expect(sockets[0]!.closed).toBeTrue();
});

test("dispose before attach or send closes the socket without sending attach or submit", () => {
  const { transport, sockets } = fakeSocketTransport();
  const submitter = prepareSubmit(transport, "local", "p1");
  sockets[0]!.emit({ type: "features", features: fullFeatures });
  submitter.dispose();
  expect(sockets[0]!.sent).toBeEmpty();
  expect(sockets[0]!.closed).toBeTrue();
});

test("reopens once if the pre-warmed socket drops before send, but never retries after submit", async () => {
  const { transport, sockets } = fakeSocketTransport();
  const submitter = prepareSubmit(transport, "local", "p1");
  sockets[0]!.emit({ type: "features", features: fullFeatures });
  sockets[0]!.drop(1006);

  const sending = submitter.send("After idle drop");
  expect(sockets).toHaveLength(2);
  sockets[1]!.emit({ type: "features", features: fullFeatures });
  expect(sockets[1]!.sent).toEqual([{ type: "attach", pane_id: "p1", cols: 80, rows: 24, keep_size: true }]);
  sockets[1]!.emit({ type: "input-ready", pane_id: "p1" });
  expect(sockets[1]!.sent[1]).toMatchObject({ type: "submit", text: "After idle drop" });
  sockets[1]!.drop(1006);
  try {
    await sending;
    throw new Error("expected failure");
  } catch (error) {
    expect(isOvisError(error)).toBeTrue();
    expect((error as { kind: string; code: string })).toMatchObject({ kind: "outcome_unknown", code: "socket_closed" });
  }
  expect(sockets).toHaveLength(2);
});

test("waits for fresh input-ready after output-recovering or ready:false before submitting", async () => {
  const { transport, sockets } = fakeSocketTransport();
  const submitter = prepareSubmit(transport, "local", "p1");
  sockets[0]!.emit({ type: "features", features: fullFeatures });
  submitter.attach();
  sockets[0]!.emit({ type: "input-ready", pane_id: "p1" });
  sockets[0]!.emit({ type: "output-recovering", pane_id: "p1" });

  const sending = submitter.send("Wait for recovery");
  expect(sockets[0]!.sent).toHaveLength(1);
  sockets[0]!.emit({ type: "input-ready", pane_id: "p1", ready: false });
  expect(sockets[0]!.sent).toHaveLength(1);
  sockets[0]!.emit({ type: "input-ready", pane_id: "p1", ready: true });
  expect(sockets[0]!.sent).toHaveLength(2);
  expect(sockets[0]!.sent[1]).toMatchObject({ type: "submit", text: "Wait for recovery" });
  sockets[0]!.emit({ type: "submit-result", id: 1, pane_id: "p1", ok: true });
  expect(await sending).toEqual({ ok: true });
});

test("propagates read-only, missing features, input_draft, and pending-messages receipts", async () => {
  const { transport, sockets } = fakeSocketTransport();
  const readonly = prepareSubmit(transport, "local", "p1");
  sockets[0]!.emit({ type: "role-ack", mode: "observe" });
  await expect(readonly.send("nope")).rejects.toMatchObject({ kind: "forbidden", code: "read_only" });
  expect(sockets).toHaveLength(1);

  const unsupported = prepareSubmit(transport, "local", "p1", { machineId: "local", paneId: "p1", binding: "codex:1" });
  sockets[1]!.emit({ type: "features", features: ["submit", "input-ready", "agent-only"] });
  await expect(unsupported.send("nope")).rejects.toMatchObject({ kind: "unsupported", code: "session_target_unsupported" });
  expect(sockets).toHaveLength(2);

  const queued = prepareSubmit(transport, "local", "p1");
  sockets[2]!.emit({ type: "features", features: fullFeatures });
  const pending = queued.send("Queued text");
  sockets[2]!.emit({ type: "input-ready", pane_id: "p1" });
  sockets[2]!.emit({ type: "submit-result", id: 1, pane_id: "p1", ok: true, pending: { id: "m1", request_id: 1, text: "Queued text", state: "queued", created_at: "0" } });
  sockets[2]!.emit({ type: "pending-messages", pane_id: "p1", messages: [], removed: [{ id: "m1", outcome: "sent" }] });
  expect(await pending).toEqual({ ok: true });
});

test("works end-to-end against fake Ovis server", async () => {
  const fake = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster: [{ pane: "p1", status: "idle", conversation: "orbit" }] }] });
  try {
    const transport = createHttpTransport({ url: fake.url });
    const submitter = prepareSubmit(transport, "local", "p1");
    await Bun.sleep(20);
    expect(fake.log.frames).toBeEmpty();
    submitter.attach();
    await Bun.sleep(20);
    expect(fake.log.frames.filter(f => f.type === "attach")).toHaveLength(1);
    const res = await submitter.send("Chart the sky\n");
    expect(res).toMatchObject({ ok: true });
    expect(fake.log.frames.filter(f => f.type === "submit")).toMatchObject([{ pane_id: "p1", text: "Chart the sky", agent_only: true }]);
  } finally {
    await fake.close();
  }
});
