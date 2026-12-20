import { createHttpTransport, OvisChannel, type HttpTransportOptions } from "@ovis/sdk/core";
import { wsEventsPath } from "@ovis/protocol/machines";
import { TERMINAL_ZSTD, zstdStream } from "@ovis/protocol/terminal-zstd";
import type { ServerMessage } from "./protocol";

interface Peer {
  frame(socket: OvisChannel, frame: ServerMessage): void;
  closed(): void;
}

interface Screen {
  geometry(cols: number, rows: number, fixed?: boolean): void;
  parse(data: string, replay?: boolean): void;
  clear(message?: string): void;
}

// A channel belongs to exactly one attachment. No frames survive its connection.
export function observePane(config: HttpTransportOptions, target: { machineId: string; paneId: string }, screen: Screen, peer?: Peer) {
  const transport = createHttpTransport(config);
  const path = wsEventsPath(target.machineId);
  const pane_id = target.paneId;
  let channel: OvisChannel | undefined;
  let attached = false;
  let timer: ReturnType<typeof setTimeout>;
  let slow = -Infinity;

  function stop(message?: string) {
    clearTimeout(timer);
    const old = channel;
    channel = undefined;
    peer?.closed();
    try {
      if (attached) old?.send({ type: "detach", pane_id });
    } catch { /* Transport already gone. */ }
    attached = false;
    old?.dispose();
    screen.clear(message);
  }
  const unavailable = () => stop("Terminal view unavailable");

  function open() {
    let grid = { cols: 120, rows: 36 };
    let sized = false;
    let stream: { id: string; offset: number; decode: ReturnType<typeof zstdStream> } | undefined;
    let requested = false;
    timer = setTimeout(unavailable, 3000);
    try {
      const socket = channel = new OvisChannel(transport, path);
      socket.subscribe({
        opened() {
          requested = true;
          try { if (!socket.setRole("observe")) unavailable(); } catch { unavailable(); }
        },
        frame(frame) {
          try {
            if (frame.type !== "role-ack" || attached) {
              peer?.frame(socket, frame);
              if (peer && frame.type === "role-ack") return;
            }
            if (frame.type === "error") return unavailable();
            if (frame.type === "terminals-lost") return stop("Terminal closed");
            if (frame.type === "snapshot") {
              grid = frame.snapshot.panes.find(p => p.pane_id === pane_id)?.grid ?? grid;
            }
            if (frame.type === "role-ack") {
              if (!requested || frame.mode !== "observe") return unavailable();
              if (attached) return;
              clearTimeout(timer);
              timer = setTimeout(unavailable, 8000);
              attached = true;
              if (!socket.send({ type: "attach", pane_id, cols: grid.cols, rows: grid.rows, flow_control: "ack", compress: TERMINAL_ZSTD })) unavailable();
            }
            if (!attached || !("pane_id" in frame) || frame.pane_id !== pane_id) return;
            switch (frame.type) {
              case "pane-exited": case "pty-exit": return stop("Terminal closed");
              case "pane-geometry":
                // An explicit fit grant is controller-only even after a role ack.
                if (frame.windows_fit && frame.fixed === false) return unavailable();
                clearTimeout(timer);
                screen.geometry(frame.cols, frame.rows, frame.fixed);
                sized = true;
                break;
              case "pty-data": {
                const { flow, zstd } = frame;
                if (!sized || (zstd !== undefined && !flow)) return unavailable();
                let data = frame.data;
                if (flow) {
                  if (stream?.id !== flow.stream_id) stream = { id: flow.stream_id, offset: 0, decode: zstdStream() };
                  const bytes = flow.offset - stream.offset;
                  if (!Number.isSafeInteger(flow.offset) || bytes < 0) return unavailable();
                  if (zstd !== undefined) data = stream.decode(zstd, bytes);
                  else if (Buffer.byteLength(data) !== bytes) return unavailable();
                  stream.offset = flow.offset;
                }
                screen.parse(data, Boolean(frame.replay || frame.paint));
                if (flow && channel === socket && !socket.send({ type: "pty-ack", pane_id,
                  stream_id: flow.stream_id, offset: flow.offset })) unavailable();
                break;
              }
            }
          } catch { unavailable(); }
        },
        closed(code) {
          const now = performance.now();
          if (code === 4008) {
            if (now - slow < 60000) return stop("Terminal too busy to show");
            slow = now;
          }
          stop();
          timer = setTimeout(open, 1000);
        },
      });
    } catch { unavailable(); }
  }
  open();
  return () => stop();
}
