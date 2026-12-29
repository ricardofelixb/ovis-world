import type { TerminalKey, TerminalWheel } from "./input";

// A draft inserts one line without Enter; controls and malformed Unicode are not literal text.
export function insertTextProblem(text: string) {
  return !text || text.length > 32_768 || /[\u0000-\u001f\u007f-\u009f\u2028\u2029\uD800-\uDFFF]/u.test(text);
}

export interface TerminalInputModes {
  readonly altScreen: boolean;
  readonly appCursor: boolean;
  readonly kittyFlags: number;
  readonly modifyOtherKeys: boolean;
  readonly mouse: "none" | "x10" | "normal" | "button" | "any";
  readonly mouseFormat: "x10" | "utf8" | "sgr" | "urxvt" | "sgrPixels";
}

const CURSOR_LETTERS: Record<string, string> = {
  Up: "A", Down: "B", Right: "C", Left: "D", Home: "H", End: "F",
};
const TILDE_CODES: Record<string, number> = {
  Insert: 2, Delete: 3, PageUp: 5, PageDown: 6,
};
const KITTY_SPECIAL: Record<string, [codepoint: number, plain: string]> = {
  Enter: [13, "\r"], Tab: [9, "\t"], Backspace: [127, "\x7f"], Escape: [27, "\x1b"],
};

// US-ANSI physical/shifted pairs for printable ASCII 0x20..0x7e (95 entries).
const UNSHIFTED = new Uint8Array(95);
const SHIFTED = new Uint8Array(95);
{
  const physical = "`1234567890-=[]\\;',./ ";
  const shifted = '~!@#$%^&*()_+{}|:"<>? ';
  for (let code = 0x20; code <= 0x7e; code++) {
    UNSHIFTED[code - 0x20] = code;
    SHIFTED[code - 0x20] = code;
  }
  for (let code = 65; code <= 90; code++) {
    UNSHIFTED[code - 0x20] = code + 32;
    SHIFTED[code - 0x20] = code;
    UNSHIFTED[code + 32 - 0x20] = code + 32;
    SHIFTED[code + 32 - 0x20] = code;
  }
  for (let i = 0; i < physical.length; i++) {
    const u = physical.charCodeAt(i), s = shifted.charCodeAt(i);
    UNSHIFTED[u - 0x20] = u;
    SHIFTED[u - 0x20] = s;
    UNSHIFTED[s - 0x20] = u;
    SHIFTED[s - 0x20] = s;
  }
}

const LEGACY_CTRL: Record<number, string> = {
  32: "\x00", 50: "\x00", 51: "\x1b", 52: "\x1c", 92: "\x1c",
  53: "\x1d", 93: "\x1d", 54: "\x1e", 55: "\x1f", 47: "\x1f", 56: "\x7f",
};
const PLAIN_ONLY_CTRL: Record<number, string> = {
  105: "\t", 109: "\r", 91: "\x1b", 96: "\x00",
};

const MOUSE_FORMAT_BY_MODE: Record<number, TerminalInputModes["mouseFormat"]> = {
  1005: "utf8", 1006: "sgr", 1015: "urxvt", 1016: "sgrPixels",
};

/**
 * Tracks input modes that ghostty-wasm's public modes() does not expose directly:
 * xterm modifyOtherKeys (CSI >4;2m / CSI >4n) and active last-wins mouse format (?1005/?1006/?1015/?1016 h/l/s/r).
 */
export class TerminalInputModeTracker {
  modifyOtherKeys = false;
  mouseFormat: TerminalInputModes["mouseFormat"] = "x10";

  private savedMouse: Partial<Record<number, boolean>> = {};
  private state: "ground" | "esc" | "csi" | "string" = "ground";
  private escIntermediate = false;
  private prefix = 0;
  private params: number[] = [];
  private param = -1;

  reset() {
    this.modifyOtherKeys = false;
    this.mouseFormat = "x10";
    this.savedMouse = {};
    this.state = "ground";
    this.escIntermediate = false;
    this.prefix = 0;
    this.params.length = 0;
    this.param = -1;
  }

  feed(data: string) {
    for (let i = 0; i < data.length; i++) {
      const code = data.charCodeAt(i);
      if (this.state === "ground" && code !== 0x1b && (code < 0x80 || code > 0x9f)) continue;
      if (code === 0x1b) {
        this.state = "esc";
        this.escIntermediate = false;
        continue;
      }
      if (code === 0x18 || code === 0x1a) {
        this.state = "ground";
        continue;
      }
      if (code === 0x9b) {
        this.startCsi();
        continue;
      }
      if (code === 0x9d || code === 0x90 || code === 0x98 || code === 0x9e || code === 0x9f) {
        this.state = "string";
        continue;
      }
      if (this.state === "ground") continue;
      if (this.state === "string") {
        if (code === 0x07 || code === 0x9c) this.state = "ground";
        continue;
      }
      if (this.state === "esc") {
        if (code < 0x20 || code === 0x7f) continue;
        if (code <= 0x2f) {
          this.escIntermediate = true;
          continue;
        }
        if (!this.escIntermediate) {
          if (code === 0x5b) { this.startCsi(); continue; }
          if (code === 0x63) {
            this.modifyOtherKeys = false;
            this.mouseFormat = "x10";
            this.savedMouse = {};
            this.state = "ground";
            continue;
          }
          if (code === 0x5d || code === 0x50 || code === 0x58 || code === 0x5e || code === 0x5f) {
            this.state = "string";
            continue;
          }
        }
        if (code >= 0x30 && code <= 0x7e) this.state = "ground";
        continue;
      }
      // CSI state
      if (code < 0x20 || code === 0x7f) continue;
      if (code >= 0x30 && code <= 0x39) {
        this.param = this.param < 0 ? code - 0x30 : Math.min(this.param * 10 + (code - 0x30), 65535);
        continue;
      }
      if (code === 0x3b) {
        if (this.params.length < 16) this.params.push(this.param < 0 ? 0 : this.param);
        this.param = -1;
        continue;
      }
      if (code === 0x3a) {
        this.prefix = -1;
        continue;
      }
      if (code >= 0x3c && code <= 0x3f) {
        if (this.prefix === 0 && this.params.length === 0 && this.param < 0) this.prefix = code;
        else this.prefix = -1;
        continue;
      }
      if (code >= 0x20 && code <= 0x2f) {
        if (this.prefix === 0 && this.params.length === 0 && this.param < 0 && code === 0x21) this.prefix = code;
        else this.prefix = -1;
        continue;
      }
      if (code >= 0x40 && code <= 0x7e) {
        if (this.param >= 0 && this.params.length < 16) this.params.push(this.param);
        this.finishCsi(code);
      }
      this.state = "ground";
    }
  }

  private startCsi() {
    this.state = "csi";
    this.prefix = 0;
    this.params.length = 0;
    this.param = -1;
  }

  private finishCsi(final: number) {
    if (this.prefix === 0x21 && final === 0x70 && this.params.length === 0) {
      // DECSTR soft reset clears modifyOtherKeys while keeping mouseFormat.
      this.modifyOtherKeys = false;
      return;
    }
    if (this.prefix === 0x3e && final === 0x6d) {
      // XTMODKEYS: CSI > [resource [; value]] m
      const resource = this.params[0] ?? 0;
      const value = this.params[1] ?? 0;
      if (resource === 0) this.modifyOtherKeys = false;
      else if (resource === 4) this.modifyOtherKeys = value === 2;
      return;
    }
    if (this.prefix === 0x3e && final === 0x6e) {
      // XTMODKEYS disable: CSI > [resource] n
      this.modifyOtherKeys = false;
      return;
    }
    if (this.prefix === 0x3f && (final === 0x68 || final === 0x6c || final === 0x73 || final === 0x72)) {
      for (let i = 0; i < this.params.length; i++) {
        const mode = this.params[i]!;
        const format = MOUSE_FORMAT_BY_MODE[mode];
        if (!format) continue;
        if (final === 0x68) this.mouseFormat = format;
        else if (final === 0x6c) this.mouseFormat = "x10";
        else if (final === 0x73) this.savedMouse[mode] = this.mouseFormat === format;
        else this.mouseFormat = this.savedMouse[mode] ? format : "x10";
      }
    }
  }
}

/**
 * Pure TypeScript terminal keyboard encoder driven by Ghostty's active modes.
 * Avoids JS<->WASM crossings and allocations on every press while matching
 * legacy xterm/VT, modifyOtherKeys, and Kitty keyboard protocol encodings.
 */
export function encodeTerminalKey(
  modes: TerminalInputModes,
  { key, text, shift, ctrl, alt }: Pick<TerminalKey, "key" | "text" | "shift" | "ctrl" | "alt">,
  agentKind?: string | null,
): string | undefined {
  if (key === "") return ctrl || alt || insertTextProblem(text) ? undefined : text;
  if (text !== "") return;
  // Ovis terminalTyping.ts overrides the terminal encoder for agent newlines and word erase.
  if (key === "Enter" && !ctrl && !alt) {
    if (!shift) return "\r";
    // Pi treats ESC CR as submit. CSI u keeps the newline editable.
    return agentKind === "pi" ? "\x1b[13;2u" : "\x1b\r";
  }
  if (key === "Backspace" && ctrl && !shift && !alt) return "\x17";

  const mod = 1 + (shift ? 1 : 0) + (alt ? 2 : 0) + (ctrl ? 4 : 0);
  const kitty = modes.kittyFlags;

  const cursorLetter = Object.hasOwn(CURSOR_LETTERS, key) ? CURSOR_LETTERS[key] : undefined;
  if (cursorLetter !== undefined) {
    if (kitty & 2) return `\x1b[1;${mod}:1${cursorLetter}`;
    if (mod > 1) return `\x1b[1;${mod}${cursorLetter}`;
    return modes.appCursor && kitty === 0 ? `\x1bO${cursorLetter}` : `\x1b[${cursorLetter}`;
  }

  const tilde = Object.hasOwn(TILDE_CODES, key) ? TILDE_CODES[key] : undefined;
  if (tilde !== undefined) {
    return mod > 1 ? `\x1b[${tilde};${mod}~` : `\x1b[${tilde}~`;
  }

  const special = Object.hasOwn(KITTY_SPECIAL, key) ? KITTY_SPECIAL[key] : undefined;
  if (special !== undefined) {
    const [cp, plain] = special;
    if (kitty !== 0) {
      if (cp !== 27 && mod === 1 && !(kitty & 8)) return plain;
      return mod > 1 ? `\x1b[${cp};${mod}u` : `\x1b[${cp}u`;
    }
    if (modes.modifyOtherKeys) {
      return mod > 1 ? `\x1b[27;${mod};${cp}~` : plain;
    }
    if (cp === 127) return ctrl ? (alt ? "\x1b\b" : "\b") : (alt ? "\x1b\x7f" : "\x7f");
    if (mod === 1) return plain;
    if (cp === 9 && mod === 2) return "\x1b[Z";
    if (mod === 3) return `\x1b${plain}`;
    return `\x1b[27;${mod};${cp}~`;
  }

  if (!(ctrl || alt) || key.length !== 1) return;
  const code = key.charCodeAt(0);
  if (code < 0x20 || code > 0x7e) return;
  const u = UNSHIFTED[code - 0x20]!;
  const s = SHIFTED[code - 0x20]!;

  if (kitty !== 0) {
    const altKey = (kitty & 4) && shift && !ctrl && s !== u ? `:${s}` : "";
    return `\x1b[${u}${altKey};${mod}u`;
  }

  if (modes.modifyOtherKeys) {
    return `\x1b[27;${mod};${shift && !ctrl ? s : u}~`;
  }

  if (!ctrl) return `\x1b${String.fromCharCode(shift ? s : u)}`;

  const plainOnly = PLAIN_ONLY_CTRL[u];
  if (plainOnly !== undefined) {
    return !shift && !alt ? plainOnly : `\x1b[${u};${mod}u`;
  }
  if (u >= 97 && u <= 122) {
    const ch = String.fromCharCode(u - 96);
    return alt ? `\x1b${ch}` : ch;
  }
  const c0 = LEGACY_CTRL[u];
  if (c0 !== undefined) return alt ? `\x1b${c0}` : c0;
  if (u === 48 || u === 49 || u === 57) {
    const ch = String.fromCharCode(u);
    return alt ? `\x1b${ch}` : ch;
  }
  return `\x1b[${u};${mod}u`;
}

/**
 * Pure TypeScript terminal mouse wheel encoder driven by Ghostty's active mouse
 * and alternate-screen modes. Drops events outside the live grid (e.g. after a
 * DECCOLM column switch) and classic X10 coords past ASCII 127.
 */
export function encodeTerminalWheel(
  modes: TerminalInputModes,
  { delta, col, row, shift, ctrl, alt }: Pick<TerminalWheel, "delta" | "col" | "row" | "shift" | "ctrl" | "alt">,
  viewCols: number,
  viewRows: number,
  liveCols: number,
  liveRows: number,
  cellW: number,
  cellH: number,
): string | undefined {
  if (!delta || !Number.isSafeInteger(delta)) return;
  const count = Math.min(Math.abs(delta), 5);
  if (modes.mouse !== "none") {
    if (modes.mouse === "x10") return;
    const x = Math.max(0, Math.min(col, Math.max(0, viewCols - 1)));
    const y = Math.max(0, Math.min(row, Math.max(0, viewRows - 1)));
    if (x >= liveCols || y >= liveRows) return;
    const cb = (delta > 0 ? 64 : 65) + (shift ? 4 : 0) + (alt ? 8 : 0) + (ctrl ? 16 : 0);
    let seq = "";
    switch (modes.mouseFormat) {
      case "sgr":
        seq = `\x1b[<${cb};${x + 1};${y + 1}M`;
        break;
      case "sgrPixels":
        seq = `\x1b[<${cb};${x * cellW};${y * cellH}M`;
        break;
      case "urxvt":
        seq = `\x1b[${cb + 32};${x + 1};${y + 1}M`;
        break;
      case "utf8":
        if (x <= 2015 && y <= 2015) seq = `\x1b[M${String.fromCodePoint(cb + 32, x + 33, y + 33)}`;
        break;
      case "x10":
        if (x <= 94 && y <= 94) seq = `\x1b[M${String.fromCharCode(cb + 32, x + 33, y + 33)}`;
        break;
    }
    return seq ? seq.repeat(count) : undefined;
  }
  if (modes.altScreen) {
    const seq = encodeTerminalKey(modes, { key: delta > 0 ? "Up" : "Down", text: "", shift: false, ctrl: false, alt: false });
    return seq ? seq.repeat(count) : undefined;
  }
  return;
}
