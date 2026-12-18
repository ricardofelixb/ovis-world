import { isDeepStrictEqual } from "node:util";
import { newEngine, type EngineCursor, type GhosttyRun } from "../ovis/ghostty";
import { insertTextProblem } from "../ovis/protocol";
import type { TerminalKey } from "./input";
import { applyTheme, localTheme } from "./theme";

const named = new Map(Object.entries({
  Enter: "ENTER", Tab: "TAB", Backspace: "BACKSPACE", Delete: "DELETE", Insert: "INSERT", Home: "HOME", End: "END",
  Left: "ARROW_LEFT", Right: "ARROW_RIGHT", Up: "ARROW_UP", Down: "ARROW_DOWN", PageUp: "PAGE_UP", PageDown: "PAGE_DOWN", Escape: "ESCAPE",
}));
const physical = "`1234567890-=[]\\;',./ ";
const shifted = '~!@#$%^&*()_+{}|:"<>? ';
const codes = "BACKQUOTE DIGIT_1 DIGIT_2 DIGIT_3 DIGIT_4 DIGIT_5 DIGIT_6 DIGIT_7 DIGIT_8 DIGIT_9 DIGIT_0 MINUS EQUAL BRACKET_LEFT BRACKET_RIGHT BACKSLASH SEMICOLON QUOTE COMMA PERIOD SLASH SPACE".split(" ");

type Cell = { text: string; width: number; fg: number | null; bg: number | null; flags: number };
type Row = { index: number; cells: Cell[] };
type Header = { agent_key: string; seq: number; cursor: EngineCursor; defaults?: ReturnType<typeof applyTheme> };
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
  private defaults?: Header["defaults"];
  private themeTimer?: ReturnType<typeof setInterval>;
  private cols = 0;
  private rows = 0;
  private seq = 0;
  private full = true;
  private previous: GhosttyRun[][] = [];
  private timer?: ReturnType<typeof setTimeout>;
  private hold?: ReturnType<typeof setTimeout>;
  private waiting?: ReturnType<typeof setTimeout>;
  onFirstGrid?: () => void;
  private next = 0;
  private encoder = new TextEncoder();

  constructor(private agent_key: string, private send: (frame: ScreenFrame) => void, private blocked = () => false,
    private theme = localTheme()) {}

  geometry(cols: number, rows: number) {
    if (!Number.isInteger(cols) || !Number.isInteger(rows) || cols < 1 || rows < 1 ||
        cols > 1000 || rows > 500 || cols * rows > 50000) throw Error("Unsupported grid");
    if (this.engine) {
      if (cols === this.cols && rows === this.rows) return;
      this.engine.resize(cols, rows, 0, 0);
      if (!this.waiting) this.schedule();
    } else this.engine = newEngine(cols, rows, held => {
      // Match Ovis's synchronized-output limit even if no more bytes arrive.
      clearTimeout(this.hold);
      if (held) this.hold = setTimeout(() => {
        this.engine?.releaseHold();
        this.schedule();
      }, 1000);
    });
    if (!this.cols) {
      let colors = this.theme();
      this.defaults = colors && applyTheme(this.engine, colors);
      // Reopen by path: Omarchy replaces the directory as well as the file.
      this.themeTimer = setInterval(() => {
        const next = this.theme();
        if (!next || next === colors || !this.engine) return;
        colors = next;
        this.defaults = applyTheme(this.engine, colors);
        this.full = true;
        if (!this.waiting) this.schedule();
      }, 500);
      this.waiting = setTimeout(() => {
        this.send({ type: "desk.terminal.status", agent_key: this.agent_key, message: "Waiting for terminal output" });
      }, 1200);
    }
    this.cols = cols;
    this.rows = rows;
    this.full = true;
  }

  parse(data: string) {
    this.engine!.write(this.encoder.encode(data));
    this.schedule();
  }

  scroll(lines: number) {
    if (!this.engine || !Number.isSafeInteger(lines) || this.engine.alternate()) return;
    const { scrollback, viewportTop } = this.engine.history();
    const offset = lines ? Math.max(0, Math.min(scrollback, scrollback - viewportTop + lines)) : 0;
    if (offset === scrollback - viewportTop) return;
    this.engine.scrollFromBottom(offset);
    this.schedule();
  }

  encode({ key, text, shift, ctrl, alt }: Pick<TerminalKey, "key" | "text" | "shift" | "ctrl" | "alt">) {
    if (!this.engine) return;
    if (key === "") return ctrl || alt || insertTextProblem(text) || /[\u2028\u2029]/.test(text) ? undefined : text;
    if (text !== "") return;
    // Ovis terminalTyping.ts overrides the terminal encoder for agent newlines and word erase.
    if (key === "Enter" && !ctrl && !alt) return shift ? "\x1b\r" : "\r";
    if (key === "Backspace" && ctrl && !shift && !alt) return "\x17";
    const mods = { shift, ctrl, alt };
    const code = named.get(key);
    if (code) return new TextDecoder().decode(this.engine.encodeKey({ key: code, mods }));
    if (!(ctrl || alt) || !/^[ -~]$/.test(key)) return;
    const index = Math.max(physical.indexOf(key), shifted.indexOf(key));
    const unshifted = physical[index] ?? key.toLowerCase();
    return new TextDecoder().decode(this.engine.encodeKey({ key: codes[index] ?? key.toUpperCase(), mods, unshifted,
      text: shift ? shifted[index] ?? key.toUpperCase() : unshifted }));
  }

  clear(message?: string) {
    clearInterval(this.themeTimer);
    clearTimeout(this.waiting);
    clearTimeout(this.hold);
    clearTimeout(this.timer);
    this.cols = 0;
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
    if (!engine || engine.syncOutput()) return;
    const dirty: Row[] = [];
    const draw = (index: number, runs: GhosttyRun[]) => {
      // Moving the cursor can invalidate a row without changing its cells.
      if (!this.full && isDeepStrictEqual(this.previous[index], runs)) return;
      this.previous[index] = runs;
      dirty.push({ index, cells: expand(cols, runs) });
    };
    if (this.full) engine.frameAll(draw);
    else if (!engine.frame(draw)) return;
    const header = { agent_key, seq: ++this.seq, cursor: engine.cursorState(), defaults: this.defaults };
    this.next = performance.now() + 1000 / 30;
    if (this.full) this.send({ ...header, type: "desk.terminal.grid", cols, rows, cells: dirty.flatMap(r => r.cells) });
    else this.send({ ...header, type: "desk.terminal.rows", rows: dirty });
    this.full = false;
    if (this.waiting) {
      clearTimeout(this.waiting);
      this.waiting = undefined;
      this.onFirstGrid?.();
    }
  }
}
