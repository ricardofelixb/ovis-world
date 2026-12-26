import { insertTextProblem } from "../ovis/protocol";
import type { TerminalKey, TerminalWheel } from "./input";

export interface TerminalInputModes {
  readonly altScreen: boolean;
  readonly appCursor: boolean;
  readonly kittyFlags: number;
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
  if (key === "") return ctrl || alt || insertTextProblem(text) || /[\u2028\u2029]/.test(text) ? undefined : text;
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
 * and alternate-screen modes. Drops classic X10 coords past ASCII 127 instead of
 * emitting UTF-8 replacement bytes on a string wire.
 */
export function encodeTerminalWheel(
  modes: TerminalInputModes,
  { delta, col, row, shift, ctrl, alt }: Pick<TerminalWheel, "delta" | "col" | "row" | "shift" | "ctrl" | "alt">,
  cols: number,
  rows: number,
  cellW: number,
  cellH: number,
): string | undefined {
  if (!delta || !Number.isSafeInteger(delta)) return;
  const count = Math.min(Math.abs(delta), 5);
  if (modes.mouse !== "none") {
    if (modes.mouse === "x10") return;
    const cb = (delta > 0 ? 64 : 65) + (shift ? 4 : 0) + (alt ? 8 : 0) + (ctrl ? 16 : 0);
    const x = Math.max(0, Math.min(col, Math.max(0, cols - 1)));
    const y = Math.max(0, Math.min(row, Math.max(0, rows - 1)));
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
