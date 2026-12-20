import { createHttpTransport, OvisChannel, type HttpTransportOptions } from "@ovis/sdk/core";
import { wsEventsPath } from "@ovis/protocol/machines";
import type { ServerMessage, ServerFeature } from "./protocol";

export type TerminalLoss = (machineId: string, paneId?: string) => void;
type Role = "observe" | "interact";
type Size = { cols: number; rows: number };
interface Listener {
  opened(): void;
  frame(socket: OvisChannel, frame: ServerMessage): void;
  closed(message?: string): void;
}
const unavailable = "Terminal view unavailable";

// One reader owns the wire order, including replies still in flight at detach.
function machineSocket(transport: ReturnType<typeof createHttpTransport>, id: string, lost?: TerminalLoss) {
  let channel: OvisChannel | undefined, listener: Listener | undefined;
  let features: ServerFeature[] | undefined;
  let role: Role | undefined;
  // Panes detached since the last role reply. Their late frames carry no
  // attachment id, so returning to one waits for a role reply as a barrier.
  const fenced = new Set<string>();
  const pending: Role[] = [];
  const retired = new Set<string>();
  const grids = new Map<string, Size>();
  let slow = -Infinity;
  let timer: ReturnType<typeof setTimeout> | undefined;

  function close(message?: string) {
    clearTimeout(timer);
    timer = undefined;
    const socket = channel;
    channel = role = features = undefined;
    pending.length = 0;
    listener?.closed(message);
    fenced.clear();
    socket?.dispose();
    retired.clear();
    grids.clear();
  }
  function request(mode: Role) {
    if (!channel) return;
    try {
      pending.push(mode);
      timer ??= setTimeout(() => close(unavailable), 3000);
      if (!channel.setRole(mode)) close(unavailable);
    } catch { close(unavailable); }
  }
  function open() {
    timer = setTimeout(() => close(unavailable), 3000);
    try {
      const socket = channel = new OvisChannel(transport, wsEventsPath(id));
      socket.subscribe({
        opened() {
          request("observe");
          listener?.opened();
        },
        frame(f) {
          if (channel !== socket) return;
          if ((f.type === "features" || f.type === "snapshot") && f.features) features = f.features;
          if (f.type === "snapshot") {
            grids.clear();
            for (const pane of f.snapshot.panes) if (pane.grid) grids.set(pane.pane_id, pane.grid);
          }
          if (f.type === "pane-geometry" && !fenced.has(f.pane_id)) grids.set(f.pane_id, { cols: f.cols, rows: f.rows });
          if (f.type === "role-ack") {
            // Role replies have no request id. Drain cancelled generations in FIFO
            // order; never dispatch an intermediate ack to the current desk.
            const expected = pending.shift();
            if (!expected || (expected !== f.mode && f.mode !== "observe")) return close(unavailable);
            if (pending.length) return;
            fenced.clear();
            clearTimeout(timer);
            timer = undefined;
            role = f.mode;
          }
          // Loss applies to parked desks too, even with no active listener.
          if (f.type === "terminals-lost") { grids.clear(); lost?.(id); }
          if (f.type === "pane-exited" || f.type === "pty-exit") { grids.delete(f.pane_id); lost?.(id, f.pane_id); }
          if (!listener && (f.type === "error" || f.type === "terminals-lost")) return close();
          listener?.frame(socket, f);
        },
        closed(code) {
          if (socket !== channel) return;
          const now = performance.now();
          if (code === 4008) {
            if (now - slow < 60000) return close("Terminal too busy to show");
            slow = now;
          }
          close();
          timer = setTimeout(open, 1000);
        },
      });
    } catch { close(unavailable); }
  }
  open();
  return {
    retired,
    grid: (pane: string) => grids.get(pane),
    setGrid(pane: string, size: Size) { grids.set(pane, size); },
    subscribe(next: Listener) {
      listener = next;
      if (!channel && !timer) open();
      else if (channel && (role || pending.length)) {
        if (features) next.frame(channel, { type: "features", features, connection: "" });
        next.opened();
      }
    },
    select(mode: Role, pane: string) {
      if (!channel || (!role && !pending.length)) return;
      if (fenced.has(pane) || (pending.at(-1) ?? role) !== mode) {
        request(mode);
      } else if (pending.length) return;
      else listener?.frame(channel, { type: "role-ack", mode });
    },
    detached(pane: string) {
      // Releasing the last viewer can reset the PTY without a geometry reply.
      grids.delete(pane);
      fenced.add(pane);
    },
    release() {
      listener = undefined;
      // Leave the channel read-only while idle, including cancelled interact requests.
      if ((pending.at(-1) ?? role) === "interact") request("observe");
    },
    fail() { if (channel) close(unavailable); },
    dispose() { close(); listener = undefined; },
  };
}

export function terminalPool(config: HttpTransportOptions, lost?: TerminalLoss) {
  const transport = createHttpTransport(config);
  const machines = new Map<string, ReturnType<typeof machineSocket>>();
  function get(id: string) {
    let socket = machines.get(id);
    if (!socket) machines.set(id, socket = machineSocket(transport, id, lost));
    return socket;
  }
  function sync(ids: string[]) {
    const connected = new Set(ids);
    for (const [id, socket] of machines) if (!connected.has(id)) {
      machines.delete(id);
      socket.dispose();
    }
    for (const id of connected) get(id);
  }
  return { get, sync, dispose: () => sync([]) };
}
