import assert from "node:assert/strict";
import type { ClientMessage, ServerMessage } from "../../src/ovis/protocol";

export type Trace = { socket: string; frame: ClientMessage | ServerMessage };

export function checkFrames(events: Trace[], direct: boolean) {
  // Role replies carry no request id, so a warm socket answers them in order.
  type Grant = { requested: string[]; ack?: string; pane?: string; attached?: boolean; ready?: boolean };
  const sockets = new Map<string, Grant>();
  const writes: ClientMessage[] = [];
  let attaches = 0;
  for (const { socket, frame } of events) {
    const grant: Grant = sockets.get(socket) ?? { requested: [] };
    sockets.set(socket, grant);
    switch (frame.type) {
      case "role":
        assert(frame.mode === "observe" || direct);
        grant.requested.push(frame.mode);
        delete grant.ack;
        grant.attached = grant.ready = false;
        break;
      case "role-ack": {
        const expected = grant.requested.shift();
        assert(expected === frame.mode || (expected && frame.mode === "observe"));
        if (!grant.requested.length) grant.ack = frame.mode;
        break;
      }
      case "attach":
        assert.equal(frame.flow_control, "ack");
        assert.equal(frame.compress, "zstd");
        assert(!grant.requested.length && !grant.attached);
        if (grant.ack === "interact") assert(direct && frame.pane_id === "p1");
        else assert.equal(grant.ack, "observe");
        grant.pane = frame.pane_id;
        grant.attached = true;
        grant.ready = false;
        attaches++;
        break;
      case "input-ready":
        grant.ready = grant.attached && frame.ready !== false && grant.pane === frame.pane_id;
        break;
      case "output-recovering": case "detach":
        grant.ready = false;
        if (frame.type === "detach") grant.attached = false;
        delete grant.pane;
        break;
      case "pane-moved":
        if (frame.from === grant.pane) {
          grant.ready = false;
          delete grant.pane;
        }
        break;
      case "insert": case "keys": case "input":
        assert(direct && grant.ready && grant.ack === "interact" && grant.pane === frame.pane_id && frame.pane_id === "p1");
        assert(frame.id && !("stop" in frame) && !("automatic" in frame));
        writes.push(frame);
        break;
      case "resize":
        assert(direct && grant.ready && grant.ack === "interact" && grant.pane === frame.pane_id && frame.pane_id === "p1");
        assert(Number.isSafeInteger(frame.cols) && frame.cols > 0 && Number.isSafeInteger(frame.rows) && frame.rows > 0);
        break;
      case "release-size":
        assert(direct && grant.ack === "interact" && grant.pane === frame.pane_id && frame.pane_id === "p1");
        break;
      case "submit": case "take-over": case "secret": case "pending-action":
        assert.fail(`unexpected ${frame.type}`);
    }
  }
  assert(attaches > 0);
  return writes;
}
