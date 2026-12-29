import { insertTextProblem } from "../terminal/encode";
import type { DeskBackendFactory } from "../terminal/focus";
import { validTerminalGrid, type TerminalGrid } from "../terminal/input";
import { CELL_H, CELL_W } from "../terminal/ghostty";
import { RESIZE, type connectHc, type HcChannel } from "./client";
import type { HcRoster } from "./roster";

export type HcTerminals = { client: Awaited<ReturnType<typeof connectHc>>; roster: HcRoster };
type View = { channel?: HcChannel; seat?: { grid: TerminalGrid; pending: TerminalGrid; id?: string } };

// Leave an incomplete UTF-8 suffix uncredited until it can be parsed.
function textEnd(bytes: Buffer) {
  let i = bytes.length - 1;
  while (i >= 0 && bytes.length - i < 4 && (bytes[i]! & 0xc0) === 0x80) i--;
  const lead = bytes[i] ?? 0;
  const width = lead >= 0xf0 && lead <= 0xf4 ? 4 : lead >= 0xe0 && lead <= 0xef ? 3 : lead >= 0xc2 && lead <= 0xdf ? 2 : 1;
  return bytes.length - i < width ? i : bytes.length;
}

export function hcDesk(connection: () => HcTerminals | undefined): DeskBackendFactory {
  return (_lost, theme) => ({ attach(agent, screen, state) {
    const scope = connection();
    const terminal = () => {
      if (!scope || scope.client !== connection()?.client) return;
      const record = scope.roster.terminal(agent.machineId, agent.paneId);
      if (record && agent.terminalId === `${agent.paneId}:${record.created_ms}`) return record;
    };
    let current: View | undefined;
    let observed: TerminalGrid | undefined;
    let retryTimer: ReturnType<typeof setTimeout> | undefined;
    const retryWatch = () => { retryTimer = setTimeout(() => attach(), 1000); };
    const drop = (message?: string) => {
      const view = current;
      current = undefined;
      view?.channel?.close();
      if (view?.seat) state(undefined, message);
    };
    const resize = (view: View, target: TerminalGrid) => {
      const seat = view.seat!;
      if (target.cols === seat.grid.cols && target.rows === seat.grid.rows) return;
      seat.grid = target;
      screen.geometry(target.cols, target.rows, false, true);
      view.channel!.resize(target.cols, target.rows);
    };
    function attach(grid?: TerminalGrid) {
      clearTimeout(retryTimer);
      const record = terminal();
      const cols = grid?.cols ?? record?.cols, rows = grid?.rows ?? record?.rows;
      if (!record || !validTerminalGrid(cols, rows)) {
        if (grid) state();
        else if (record) retryWatch();
        return;
      }
      const view: View = grid ? { seat: { grid, pending: grid } } : {};
      current = view;
      const observer = !view.seat;
      const colors = theme();
      const decoder = new TextDecoder("utf-8", { ignoreBOM: true });
      let tail: Buffer | undefined;
      let replay = true, ready = false;
      function lost(message?: string, retry = false) {
        if (current !== view) return;
        drop(message);
        if (message) screen.status(message);
        if (retry) retryWatch();
      }
      void scope!.client.stream<{ channel: number; resize_notifications?: boolean }>("terminal.attach", {
        terminal: record.address, cols, rows, observe: observer, ...(observer && { resize_notifications: true }),
        display: { fg: colors?.foreground, bg: colors?.background, cursor: colors?.bright_foreground, cell: [CELL_W, CELL_H] },
      }, {
        control(kind, bytes) {
          if (!observer || kind !== RESIZE) return;
          if (bytes.length !== 4) return lost("Invalid terminal grid");
          const cols = bytes.readUInt16LE(), rows = bytes.readUInt16LE(2);
          observed = { cols, rows };
          if (!validTerminalGrid(cols, rows)) return lost("Unsupported terminal grid", true);
          screen.observedGeometry(cols, rows);
          ready = replay = true;
        },
        data(bytes) {
          if (!ready) return lost("Terminal paint arrived before its grid");
          const chunk = tail ? Buffer.concat([tail, bytes]) : bytes;
          const consumed = textEnd(chunk);
          tail = consumed < chunk.length ? Buffer.from(chunk.subarray(consumed)) : undefined;
          if (!consumed) return 0;
          screen.parse(decoder.decode(chunk.subarray(0, consumed)), replay);
          if (replay && view.seat) {
            resize(view, view.seat.pending);
            view.seat.id = crypto.randomUUID();
            state(view.seat.id);
          }
          replay = false;
          return consumed;
        },
        close(bytes) {
          let final = false;
          if (bytes.length) {
            try {
              const end = JSON.parse(bytes.toString());
              final = end.finished_ms !== null && typeof end.reason === "string" && end.reason !== "signaled";
            } catch { /* A dropped stream need not include an exit record. */ }
          }
          lost(final ? "Terminal closed" : undefined, !final);
        },
        disconnect() { lost(); },
      }, (reply, channel) => {
        if (current !== view) return channel.close();
        view.channel = channel;
        if (observer && reply.resize_notifications !== true) return lost("Terminal resize notifications unavailable");
        // Do not mix an authoritative first paint into the previous viewer's scrollback or modes.
        screen.park();
        if (grid) {
          screen.geometry(grid.cols, grid.rows);
          ready = true;
        }
      }).catch(error => {
        const finished = error?.kind === "finished" || error?.kind === "not_found";
        lost(finished ? "Terminal closed" : "Terminal unavailable", !finished);
      });
    }
    function end() {
      if (!current?.seat) return;
      drop();
      attach();
    }
    const input = (id: string) => id && current?.seat?.id === id ? current.channel : undefined;
    attach();
    return { stop() { clearTimeout(retryTimer); drop(); }, peer: {
      begin(grid) {
        if (current?.seat) return;
        if (!grid) {
          const record = terminal();
          const cols = observed?.cols ?? record?.cols, rows = observed?.rows ?? record?.rows;
          if (cols === undefined || rows === undefined || !validTerminalGrid(cols, rows)) return state();
          grid = { cols, rows };
        }
        drop();
        attach(grid);
      },
      end, lose: end,
      inputId: () => current?.seat?.id,
      key(msg) {
        const channel = input(msg.input_id);
        const text = channel && screen.encode(msg, agent.agentKind);
        if (text) channel.data(text);
      },
      wheel(msg) {
        const channel = input(msg.input_id);
        const text = channel && screen.encodeWheel(msg);
        if (text) channel.data(text);
      },
      resize(cols, rows) {
        const view = current;
        if (!view?.seat) return;
        const target = { cols, rows };
        if (view.seat.id) resize(view, target);
        else view.seat.pending = target;
      },
      async insert(id, text, owner, safe) {
        if (owner.aborted || !safe() || insertTextProblem(text)) return false;
        return input(id)?.data(text) ?? false;
      },
    } };
  } });
}
