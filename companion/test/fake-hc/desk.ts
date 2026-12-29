import assert from "node:assert/strict";
import type { Terminal } from "../../src/hc/roster";
import { fakeHc, frame, rpc } from ".";

export function deskRow(address: string, state = "idle"): Terminal {
  return { address, state: "live", created_ms: 1, cols: 80, rows: 24, cwd: "/lab", argv: ["pi"], status: { state, app: "pi" } };
}

export async function fakeDesk(terminals = [deskRow("p1")], paint = "Observatory ready") {
  const active = new Map<import("node:net").Socket, Map<number, { terminal: string; observe: boolean }>>();
  const writes: string[] = [];
  let channel = 1, seq = 0;
  const core = await fakeHc({ terminals, onCall({ method, id, params }, peer) {
    if (method !== "terminal.attach") return;
    const { terminal, observe, cols, rows } = params as { terminal: string; observe: boolean; cols: number; rows: number };
    const record = terminals.find(row => row.address === terminal);
    assert(record);
    const size = Buffer.alloc(4);
    size.writeUInt16LE(cols, 0); size.writeUInt16LE(rows, 2);
    if (!active.has(peer)) {
      active.set(peer, new Map());
      peer.once("close", () => active.delete(peer));
    }
    active.get(peer)!.set(++channel, { terminal, observe });
    peer.write(Buffer.concat([rpc(id, { channel, terminal: record, resize_notifications: true }),
      ...(observe ? [frame(channel, 3, size)] : []), frame(channel, 0, paint)]));
    return true;
  }, onControl(control, peer) {
    const stream = active.get(peer)?.get(control.channel);
    if (!stream) return;
    if (control.kind === 2) active.get(peer)!.delete(control.channel);
    if (control.kind !== 0) return;
    assert(!stream.observe, "observer wrote to the terminal");
    const text = control.payload.toString();
    writes.push(text);
    output(text === "\r" ? "\r\nReply received" : text.replace("\x1b\r", "\r\n"), stream.terminal);
  } });
  function output(text: string, terminal = "p1") {
    for (const [peer, streams] of active) for (const [id, stream] of streams) {
      if (stream.terminal === terminal) peer.write(frame(id, 0, text));
    }
  }
  function event(terminal: string, type: string, data: object) {
    core.notify({ jsonrpc: "2.0", method: "event", params: { seq: ++seq, terminal, type, data } });
  }
  return { ...core, writes, output, status(terminal: string, state: string) {
    const record = terminals.find(row => row.address === terminal)!;
    record.status = { ...record.status, state };
    event(terminal, "status", { status: record.status });
    if (state === "done") {
      record.turn = (record.turn ?? 0) + 1;
      event(terminal, "turn", { turn: record.turn });
    }
  } };
}
