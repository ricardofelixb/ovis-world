import { isDeepStrictEqual } from "node:util";
import { newEngine, type EngineCursor, type GhosttyRun } from "../ovis/ghostty";

type Cell = { text: string; width: number; fg: number | null; bg: number | null; flags: number };
type Row = { index: number; cells: Cell[] };
type Header = { agent_key: string; seq: number; cursor: EngineCursor };
export type ScreenFrame =
  | (Header & { type: "desk.terminal.grid"; cols: number; rows: number; cells: Cell[] })
  | (Header & { type: "desk.terminal.rows"; rows: Row[] })
  | { type: "desk.terminal.status"; agent_key: string; message: string };

const blank: Cell = { text: "", width: 1, fg: null, bg: null, flags: 0 };
function expand(cols: number, runs: GhosttyRun[]) {
  const cells = Array<Cell>(cols).fill(blank);
  for (const run of runs) {
    const fg = run.fg ? parseInt(run.fg.slice(1), 16) : null;
    const bg = run.bg ? parseInt(run.bg.slice(1), 16) : null;
    let x = run.x;
    for (const { text, wide } of run.cells) {
      cells[x++] = { text, width: wide ? 2 : 1, fg, bg, flags: run.flags };
      if (wide) cells[x++] = { ...blank, width: 0 };
    }
  }
  return cells;
}

export class TerminalScreen {
  private engine?: ReturnType<typeof newEngine>;
  private cols = 0;
  private rows = 0;
  private seq = 0;
  private full = true;
  private previous: GhosttyRun[][] = [];
  private timer?: ReturnType<typeof setTimeout>;
  private next = 0;
  private encoder = new TextEncoder();

  constructor(private agent_key: string, private send: (frame: ScreenFrame) => void, private blocked = () => false) {}

  geometry(cols: number, rows: number) {
    if (!Number.isInteger(cols) || !Number.isInteger(rows) || cols < 1 || rows < 1 ||
        cols > 1000 || rows > 500 || cols * rows > 50000) throw Error("Unsupported grid");
    if (this.engine) {
      if (cols === this.cols && rows === this.rows) return;
      this.engine.resize(cols, rows, 0, 0);
      this.schedule();
    } else this.engine = newEngine(cols, rows);
    this.cols = cols;
    this.rows = rows;
    this.full = true;
  }

  parse(data: string) {
    this.engine!.write(this.encoder.encode(data));
    this.schedule();
  }

  clear(message?: string) {
    clearTimeout(this.timer);
    this.timer = undefined;
    this.engine?.dispose();
    this.engine = undefined;
    this.previous = [];
    this.send({ type: "desk.terminal.status", agent_key: this.agent_key, message: message ?? "" });
  }

  // Leave dirty bits in Ghostty while IPC drains. Only parsing is on the credit path.
  private schedule() {
    this.timer ??= setTimeout(() => {
      this.timer = undefined;
      if (this.blocked()) {
        this.next = performance.now() + 34;
        return this.schedule();
      }
      this.flush();
    }, Math.max(0, Math.ceil(this.next - performance.now())));
  }

  private flush() {
    const { engine, cols, rows, agent_key } = this;
    if (!engine) return;
    const dirty: Row[] = [];
    const draw = (index: number, runs: GhosttyRun[]) => {
      // Moving the cursor can invalidate a row without changing its cells.
      if (!this.full && isDeepStrictEqual(this.previous[index], runs)) return;
      this.previous[index] = runs;
      dirty.push({ index, cells: expand(cols, runs) });
    };
    if (this.full) engine.frameAll(draw);
    else if (!engine.frame(draw)) return;
    const header = { agent_key, seq: ++this.seq, cursor: engine.cursorState() };
    this.next = performance.now() + 1000 / 30;
    if (this.full) this.send({ ...header, type: "desk.terminal.grid", cols, rows, cells: dirty.flatMap(r => r.cells) });
    else this.send({ ...header, type: "desk.terminal.rows", rows: dirty });
    this.full = false;
  }
}
