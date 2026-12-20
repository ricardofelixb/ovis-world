import { TERMINAL_ZSTD_MIN_BYTES, type ClientMessage, type ServerMessage } from "../../src/ovis/protocol";

import { constants, createZstdCompress } from "node:zlib";

// Flush, don't end: the second block can reference the first block's history.
// Short output goes plain and never enters the stream, as Ovis sends it.
export async function replayBlocks(parts: string[]) {
  const encoder = createZstdCompress();
  const chunks: Buffer[] = [];
  encoder.on("data", chunk => chunks.push(chunk));
  const blocks = [];
  try {
    for (const data of parts) {
      if (Buffer.byteLength(data) < TERMINAL_ZSTD_MIN_BYTES) {
        blocks.push({ data, zstd: undefined });
        continue;
      }
      encoder.write(data);
      await new Promise<void>(resolve => encoder.flush(constants.ZSTD_e_flush, resolve));
      blocks.push({ data, zstd: Buffer.concat(chunks.splice(0)).toString("base64") });
    }
    return blocks;
  } finally { encoder.close(); }
}

// Models the Ovis host terminal output window hard byte limit (without adaptive pause timers).
export class Terminal {
  private generation = 0;
  private streams = new Map<string, { id: string; sent: number; acked: number }>();
  private sizes = new Map<string, { cols: number; rows: number }>();
  private initial: { cols: number; rows: number };
  private fixed: boolean;
  observe = false;

  constructor(private send: (frame: ServerMessage) => void, private close: () => void, private silentAttach = false,
    geometry?: { cols: number; rows: number; fixed?: boolean }, private replay?: Awaited<ReturnType<typeof replayBlocks>>) {
    this.initial = { cols: geometry?.cols ?? 80, rows: geometry?.rows ?? 24 };
    this.fixed = Boolean(geometry?.fixed);
  }

  private geometryFrame(pane_id: string): ServerMessage {
    const size = this.sizes.get(pane_id) ?? this.initial;
    return this.fixed
      ? { type: "pane-geometry", pane_id, cols: size.cols, rows: size.rows, fixed: true }
      : { type: "pane-geometry", pane_id, cols: size.cols, rows: size.rows };
  }

  output(pane_id: string, data: string, replay?: true, paint?: true, zstd?: string) {
    const stream = this.streams.get(pane_id);
    if (!stream) return;
    stream.sent += Buffer.byteLength(data);
    if (stream.id && stream.sent - stream.acked > 1024 * 1024) return this.close();
    this.send({ type: "pty-data", pane_id, data: zstd ? "" : data, ...(zstd && { zstd }),
      ...(replay ? { replay: true as const } : {}),
      ...(paint ? { paint: true as const } : {}),
      ...(stream.id && { flow: { stream_id: stream.id, offset: stream.sent } }) });
  }

  detach(pane: string) {
    this.streams.delete(pane);
  }

  receive(frame: ClientMessage) {
    switch (frame.type) {
      // Socket role negotiation
      case "role":
        this.observe = frame.mode === "observe";
        this.send({ type: "role-ack", mode: frame.mode });
        break;
      case "attach": {
        const pane_id = frame.pane_id;
        const drives = !this.observe && !frame.keep_size;
        if (drives && !this.fixed) this.sizes.set(pane_id, { cols: frame.cols, rows: frame.rows });
        const id = frame.flow_control === "ack" ? String(++this.generation) : "";
        this.streams.set(pane_id, { id, sent: 0, acked: 0 });
        // Real Ovis omits pane-geometry when a driving attach adopts its requested grid.
        if (this.fixed || !drives) this.send(this.geometryFrame(pane_id));
        if (this.replay) {
          for (const { data, zstd } of this.replay) this.output(pane_id, data, true, true, frame.compress && id ? zstd : undefined);
        } else if (!this.silentAttach) this.output(pane_id, "Observatory ready\r\n");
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
      case "resize":
        if (this.observe) {
          this.send({ type: "error", code: "read_only", message: "Observer cannot write" });
        } else if (this.streams.has(frame.pane_id) && !this.fixed &&
          Number.isSafeInteger(frame.cols) && frame.cols > 0 && Number.isSafeInteger(frame.rows) && frame.rows > 0) {
          this.sizes.set(frame.pane_id, { cols: frame.cols, rows: frame.rows });
          this.send(this.geometryFrame(frame.pane_id));
        }
        break;
      case "release-size":
        if (this.observe) {
          this.send({ type: "error", code: "read_only", message: "Observer cannot write" });
        } else if (this.streams.has(frame.pane_id) && !this.fixed && this.sizes.delete(frame.pane_id)) {
          this.send(this.geometryFrame(frame.pane_id));
        }
        break;
      case "submit":
        if (this.observe) this.send({ type: "error", code: "read_only", message: "Observer cannot write" });
    }
  }
}
