import type { ClientMessage, ServerMessage } from "../../src/ovis/protocol";

// Ovis a422cfa0d, apps/host/core/terminals.ts and apps/host/terminal/output-window.ts.
// The fake models the hard byte limit, not the transport's adaptive pause timers.
export class Terminal {
  private generation = 0;
  private streams = new Map<string, { id: string; sent: number; acked: number }>();
  observe = false;

  constructor(private send: (frame: ServerMessage) => void, private close: () => void, private silentAttach = false) {}

  output(pane_id: string, data: string) {
    const stream = this.streams.get(pane_id);
    if (!stream) return;
    stream.sent += Buffer.byteLength(data);
    if (stream.id && stream.sent - stream.acked > 1024 * 1024) return this.close();
    this.send({ type: "pty-data", pane_id, data,
      ...(stream.id && { flow: { stream_id: stream.id, offset: stream.sent } }) });
  }

  detach(pane: string) {
    this.streams.delete(pane);
  }

  receive(frame: ClientMessage) {
    switch (frame.type) {
      // Ovis a422cfa0d, apps/host/core/socket.ts
      case "role":
        this.observe = frame.mode === "observe";
        this.send({ type: "role-ack", mode: frame.mode });
        break;
      case "attach": {
        const pane_id = frame.pane_id;
        if (this.streams.has(pane_id)) {
          this.send({ type: "pane-geometry", pane_id, cols: 80, rows: 24 });
          this.send({ type: "input-ready", pane_id });
          break;
        }
        const id = frame.flow_control === "ack" ? String(++this.generation) : "";
        this.streams.set(pane_id, { id, sent: 0, acked: 0 });
        this.send({ type: "pane-geometry", pane_id, cols: 80, rows: 24 });
        if (!this.silentAttach) this.output(pane_id, "Observatory ready\r\n");
        this.send({ type: "input-ready", pane_id });
        break;
      }
      case "pty-ack": {
        const stream = this.streams.get(frame.pane_id);
        if (!stream || stream.id !== frame.stream_id) return;
        if (!Number.isSafeInteger(frame.offset) || frame.offset < 0 || frame.offset > stream.sent) {
          this.send({ type: "error", code: "invalid_ack", message: "Invalid byte offset" });
        } else stream.acked = Math.max(frame.offset, stream.acked);
        break;
      }
      case "detach": this.detach(frame.pane_id); break;
      case "input": case "keys": case "insert":
        if (this.observe || !this.streams.has(frame.pane_id)) {
          this.send({ type: "error", code: "read_only", message: "Observer cannot write" });
        } else if (frame.id !== undefined) {
          this.send({ type: frame.type === "insert" ? "insert-result" : "input-result", id: frame.id, pane_id: frame.pane_id, ok: true });
        }
        break;
      case "resize": case "submit":
        if (this.observe) this.send({ type: "error", code: "read_only", message: "Observer cannot write" });
    }
  }
}
