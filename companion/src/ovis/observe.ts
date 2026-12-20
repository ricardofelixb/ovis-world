import type { HttpTransportOptions, OvisChannel } from "@ovis/sdk/core";
import { TERMINAL_ZSTD, zstdStream } from "@ovis/protocol/terminal-zstd";
import type { ServerMessage } from "./protocol";
import { terminalPool } from "./pool";

type Size = { cols: number; rows: number };
interface Peer {
  bind(select: (active: boolean) => void): void;
  granted(attach: (size: Size) => void, fallback: Size): void;
  frame(socket: OvisChannel, frame: ServerMessage): void;
  closed(): void;
}
interface Screen {
  geometry(cols: number, rows: number, fixed?: boolean): void;
  parse(data: string, replay?: boolean): void;
  clear(message?: string): void;
}

export function observePane(config: HttpTransportOptions, target: { machineId: string; paneId: string }, screen: Screen,
  peer?: Peer, pool = terminalPool(config)) {
  const link = pool.get(target.machineId);
  const pane_id = target.paneId;
  let grid = { cols: 120, rows: 36 };
  let attached: OvisChannel | undefined;
  let active = false, sized = false, started = false, stopped = false;
  let stream: { id: string; offset: number; decode: ReturnType<typeof zstdStream> } | undefined;
  let timer: ReturnType<typeof setTimeout> | undefined;

  function detach() {
    clearTimeout(timer);
    if (stream) link.retired.add(stream.id);
    stream = undefined;
    sized = false;
    const socket = attached;
    attached = undefined;
    if (socket) {
      link.detached(pane_id);
      try { if (!socket.send({ type: "detach", pane_id })) link.fail(); } catch { link.fail(); }
    }
  }
  function stop(message?: string) {
    if (stopped) return;
    stopped = true;
    peer?.closed();
    detach();
    if (peer) link.release();
    else pool.dispose();
    if (!peer || message) screen.clear(message);
  }
  function select(interact: boolean) {
    if (stopped) return;
    detach();
    active = interact;
    started = true;
    link.select(active ? "interact" : "observe", pane_id);
  }
  peer?.bind(select);
  // Godot sends focus, begin and size in separate messages in one turn.
  if (peer) timer = setTimeout(() => select(false), 0);
  else started = true;
  link.subscribe({
    opened() { if (started) link.select(active ? "interact" : "observe", pane_id); },
    closed(message) {
      if (stopped) return;
      peer?.closed();
      detach();
      grid = { cols: 120, rows: 36 };
      active = false;
      started = true;
      screen.clear(message);
    },
    frame(socket, frame) {
      if (stopped || ("pane_id" in frame && frame.pane_id && frame.pane_id !== pane_id)) return;
      try {
        if (frame.type === "error") return link.fail();
        if (frame.type === "terminals-lost") return stop("Terminal closed");
        if (frame.type === "snapshot") grid = frame.snapshot.panes.find(p => p.pane_id === pane_id)?.grid ?? grid;
        if (frame.type === "role-ack") {
          if (!started || attached) return;
          function attach(size: Size) {
            attached = socket;
            timer = setTimeout(link.fail, 8000);
            if (!socket.send({ type: "attach", pane_id, ...size, flow_control: "ack", compress: TERMINAL_ZSTD })) link.fail();
          }
          if (active && frame.mode === "interact") peer?.granted(attach, grid);
          else if (active) peer?.frame(socket, frame);
          else attach({ cols: grid.cols, rows: grid.rows });
          return;
        }
        if (!("pane_id" in frame)) return peer?.frame(socket, frame);
        if (attached !== socket) return;
        switch (frame.type) {
          case "pane-exited": case "pty-exit": return stop("Terminal closed");
          case "pane-geometry":
            if (frame.windows_fit && frame.fixed === false) return link.fail();
            clearTimeout(timer);
            grid = { cols: frame.cols, rows: frame.rows };
            screen.geometry(frame.cols, frame.rows, frame.fixed);
            sized = true;
            break;
          case "pty-data": {
            const { flow, zstd } = frame;
            if (flow && link.retired.has(flow.stream_id)) return;
            if (!sized || (zstd !== undefined && !flow)) return link.fail();
            let data = frame.data;
            if (flow) {
              if (stream?.id !== flow.stream_id) {
                if (stream) link.retired.add(stream.id);
                stream = { id: flow.stream_id, offset: 0, decode: zstdStream() };
              }
              const bytes = flow.offset - stream.offset;
              if (!Number.isSafeInteger(flow.offset) || bytes < 0) return link.fail();
              if (zstd !== undefined) data = stream.decode(zstd, bytes);
              else if (Buffer.byteLength(data) !== bytes) return link.fail();
              stream.offset = flow.offset;
            }
            screen.parse(data, Boolean(frame.replay || frame.paint));
            if (flow && attached === socket && !socket.send({ type: "pty-ack", pane_id, ...flow })) link.fail();
            return;
          }
        }
        if (sized) peer?.frame(socket, frame);
      } catch { link.fail(); }
    },
  });
  return () => stop();
}
