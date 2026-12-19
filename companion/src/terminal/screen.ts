import { newEngine, type EngineCursor, type GhosttyRun } from "../ovis/ghostty";
import { insertTextProblem } from "../ovis/protocol";
import type { TerminalKey, TerminalWheel } from "./input";
import { applyTheme, localTheme } from "./theme";

const named = new Map(Object.entries({
  Enter: "ENTER", Tab: "TAB", Backspace: "BACKSPACE", Delete: "DELETE", Insert: "INSERT", Home: "HOME", End: "END",
  Left: "ARROW_LEFT", Right: "ARROW_RIGHT", Up: "ARROW_UP", Down: "ARROW_DOWN", PageUp: "PAGE_UP", PageDown: "PAGE_DOWN", Escape: "ESCAPE",
}));
const physical = "`1234567890-=[]\\;',./ ";
const shifted = '~!@#$%^&*()_+{}|:"<>? ';
const codes = "BACKQUOTE DIGIT_1 DIGIT_2 DIGIT_3 DIGIT_4 DIGIT_5 DIGIT_6 DIGIT_7 DIGIT_8 DIGIT_9 DIGIT_0 MINUS EQUAL BRACKET_LEFT BRACKET_RIGHT BACKSLASH SEMICOLON QUOTE COMMA PERIOD SLASH SPACE".split(" ");
const BLANK_SPLIT = 8;
const INTERACTIVE_MAX_ROWS = 4;
const INTERACTIVE_MAX_BYTES = 1024;

export type CompactRun =
  | [x: number, text: string]
  | [x: number, text: string, fg: number | null]
  | [x: number, text: string, fg: number | null, bg: number | null]
  | [x: number, text: string, fg: number | null, bg: number | null, flags: number]
  | [x: number, text: string, fg: number | null, bg: number | null, flags: number, width: 1 | 2];
type Row = { index: number; runs: CompactRun[] };
type Header = {
  agent_key: string; seq: number; cursor: EngineCursor; defaults?: ReturnType<typeof applyTheme>;
  mouse: boolean; alternate: boolean;
};
export type ScreenFrame =
  | (Header & { type: "desk.terminal.grid"; cols: number; rows: number; runs: CompactRun[][] })
  | (Header & { type: "desk.terminal.rows"; cols: number; rows: Row[] })
  | { type: "desk.terminal.status"; agent_key: string; message: string };

function runsEqual(a: GhosttyRun[] | undefined, b: GhosttyRun[]): boolean {
  if (!a || a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    const ra = a[i]!, rb = b[i]!;
    if (ra.x !== rb.x || ra.fg !== rb.fg || ra.bg !== rb.bg || ra.flags !== rb.flags) return false;
    const ca = ra.cells, cb = rb.cells;
    if (ca.length !== cb.length) return false;
    for (let j = 0; j < ca.length; j++) {
      const aCell = ca[j]!, bCell = cb[j]!;
      if (aCell !== bCell && (aCell.text !== bCell.text || aCell.wide !== bCell.wide)) return false;
    }
  }
  return true;
}

function pushNarrow(out: CompactRun[], x: number, text: string, fg: number | null, bg: number | null, flags: number) {
  if (!text) return;
  if (flags) out.push([x, text, fg, bg, flags]);
  else if (bg !== null) out.push([x, text, fg, bg]);
  else if (fg !== null) out.push([x, text, fg]);
  else out.push([x, text]);
}

function encodeRuns(runs: GhosttyRun[]): CompactRun[] {
  const out: CompactRun[] = [];
  for (const run of runs) {
    const fg = run.fg ? parseInt(run.fg.slice(1), 16) : null;
    const bg = run.bg ? parseInt(run.bg.slice(1), 16) : null;
    const flags = run.flags;
    const plain = fg === null && bg === null && flags === 0;
    let x = run.x;
    let buf = "";
    let bufX = -1;
    let spaces = 0;
    const flushBuf = () => {
      if (buf) {
        pushNarrow(out, bufX, buf, fg, bg, flags);
        buf = "";
        bufX = -1;
      }
      spaces = 0;
    };
    for (const { text, wide } of run.cells) {
      if (plain && !wide && (text === " " || text === "")) {
        if (buf && ++spaces >= BLANK_SPLIT) flushBuf();
        x++;
        continue;
      }
      if (!wide && text.length === 1) {
        if (!buf) bufX = x;
        else if (spaces) { buf += " ".repeat(spaces); spaces = 0; }
        buf += text;
        x++;
      } else {
        flushBuf();
        out.push([x, text, fg, bg, flags, wide ? 2 : 1]);
        x += wide ? 2 : 1;
      }
    }
    flushBuf();
  }
  return out;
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
  private pendingBytes = 0;
  private wasBlocked = false;
  private lastMouse = false;
  private lastAlternate = false;
  private encoder = new TextEncoder();
  private decoder = new TextDecoder();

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
    const encoded = this.encoder.encode(data);
    this.pendingBytes += encoded.length;
    this.engine!.write(encoded);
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
    if (code) return this.decoder.decode(this.engine.encodeKey({ key: code, mods }));
    if (!(ctrl || alt) || !/^[ -~]$/.test(key)) return;
    const index = Math.max(physical.indexOf(key), shifted.indexOf(key));
    const unshifted = physical[index] ?? key.toLowerCase();
    return this.decoder.decode(this.engine.encodeKey({ key: codes[index] ?? key.toUpperCase(), mods, unshifted,
      text: shift ? shifted[index] ?? key.toUpperCase() : unshifted }));
  }

  encodeWheel({ delta, col, row, shift, ctrl, alt }: Pick<TerminalWheel, "delta" | "col" | "row" | "shift" | "ctrl" | "alt">) {
    if (!this.engine || !delta || !Number.isSafeInteger(delta)) return;
    const count = Math.min(Math.abs(delta), 5);
    if (this.engine.mouseMode() !== "none") {
      const seq = this.decoder.decode(this.engine.encodeMouse({
        action: "press",
        button: delta > 0 ? "wheelUp" : "wheelDown",
        col: Math.max(0, Math.min(col, Math.max(0, this.cols - 1))),
        row: Math.max(0, Math.min(row, Math.max(0, this.rows - 1))),
        mods: { shift, ctrl, alt },
      }));
      return seq ? seq.repeat(count) : undefined;
    }
    if (this.engine.alternate()) {
      const seq = this.decoder.decode(this.engine.encodeKey({
        key: delta > 0 ? "ARROW_UP" : "ARROW_DOWN",
        mods: {},
      }));
      return seq ? seq.repeat(count) : undefined;
    }
    return;
  }

  clear(message?: string) {
    clearInterval(this.themeTimer);
    clearTimeout(this.waiting);
    clearTimeout(this.hold);
    clearTimeout(this.timer);
    this.cols = 0;
    this.next = 0;
    this.pendingBytes = 0;
    this.wasBlocked = false;
    this.lastMouse = false;
    this.lastAlternate = false;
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
        this.wasBlocked = true;
        this.next = performance.now() + 34;
        return this.schedule();
      }
      this.flush();
    }, Math.max(0, Math.ceil(this.next - performance.now())));
  }

  private flush() {
    const { engine, cols, rows, agent_key } = this;
    if (!engine || engine.syncOutput()) return;
    const bytes = this.pendingBytes;
    const wasBlocked = this.wasBlocked;
    this.pendingBytes = 0;
    this.wasBlocked = false;
    const mouse = engine.mouseMode() !== "none";
    const alternate = engine.alternate();
    if (this.full) {
      const grid: CompactRun[][] = Array.from({ length: rows }, () => []);
      this.previous.length = rows;
      engine.frameAll((index, runs) => {
        this.previous[index] = runs;
        grid[index] = encodeRuns(runs);
      });
      this.lastMouse = mouse;
      this.lastAlternate = alternate;
      const header = { agent_key, seq: ++this.seq, cursor: engine.cursorState(), defaults: this.defaults, mouse, alternate };
      this.next = performance.now() + 1000 / 30;
      this.send({ ...header, type: "desk.terminal.grid", cols, rows, runs: grid });
      this.full = false;
    } else {
      const dirty: Row[] = [];
      const changed = engine.frame((index, runs) => {
        // Moving the cursor can invalidate a row without changing its cells.
        if (runsEqual(this.previous[index], runs)) return;
        this.previous[index] = runs;
        dirty.push({ index, runs: encodeRuns(runs) });
      });
      if (!changed && mouse === this.lastMouse && alternate === this.lastAlternate) return;
      this.lastMouse = mouse;
      this.lastAlternate = alternate;
      const header = { agent_key, seq: ++this.seq, cursor: engine.cursorState(), defaults: this.defaults, mouse, alternate };
      const interactive = !wasBlocked && dirty.length <= INTERACTIVE_MAX_ROWS && bytes <= INTERACTIVE_MAX_BYTES;
      this.next = performance.now() + 1000 / (interactive ? 60 : 30);
      this.send({ ...header, type: "desk.terminal.rows", cols, rows: dirty });
    }
    if (this.waiting) {
      clearTimeout(this.waiting);
      this.waiting = undefined;
      this.onFirstGrid?.();
    }
  }
}
