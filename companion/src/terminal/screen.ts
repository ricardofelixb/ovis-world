import { deflateSync } from "node:zlib";
import { CELL_H, CELL_W, newEngine, type EngineCell, type EngineCursor, type EngineRowText,
  type GhosttyImage, type GhosttyPixels, type GhosttyRun, type WrittenColor } from "../ovis/ghostty";
import { isAbsolutePath, isFilePath } from "../ovis/files";
import { fileUriPath, insertTextProblem } from "../ovis/protocol";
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
const RESIZE_NO_REDRAW_MS = 450;
const RESIZE_SETTLE_MS = 100;
const RESIZE_MAX_WAIT_MS = 800;
// Replay blocks arrive back to back; a screen still blank after this is really blank.
const STALE_BLANK_MS = 250;

type VtState = "ground" | "esc" | "esc_intermediate" | "csi" | "osc" | "st_string";

function writtenColorEqual(a: WrittenColor | null, b: WrittenColor | null): boolean {
  if (a === b) return true;
  if (!Array.isArray(a) || !Array.isArray(b)) return false;
  return a[0] === b[0] && a[1] === b[1] && a[2] === b[2];
}

function rowPaintedVisibleCell(before: EngineCell[] | null, after: EngineCell[] | null): boolean {
  if (!after) return false;
  for (let col = 0; col < after.length; col++) {
    const cur = after[col]!;
    if (cur.text === "" || cur.text === " ") continue;
    const prev = before?.[col];
    if (!prev || prev.text !== cur.text || prev.width !== cur.width || prev.flags !== cur.flags ||
        !writtenColorEqual(prev.fg, cur.fg) || !writtenColorEqual(prev.bg, cur.bg)) {
      return true;
    }
  }
  return false;
}
const MAX_URL_LENGTH = 2048;
const URL_RE = /https?:\/\/[^\s<>\u0000-\u001f\u007f-\u009f]+/gi;
const UNSAFE_URL_CHARS_RE = /[\s\u0000-\u001f\u007f-\u009f]/;
// A file URI, or a path from a Windows drive, the root or home.
const FILE_START = String.raw`(?:file:\/\/\/(?:[a-z]:\/)?|(?<![\p{L}\p{N}_])[a-z]:(?:\\|\/(?!\/))|~?\/)`;
const FILE_RE = new RegExp(String.raw`${FILE_START}[^\s<>"'\x60|:,;\u0000-\u001f\u007f-\u009f\u2500-\u257f]*`, "giu");
// Quotes hold a whole path, spaces included. A second path inside makes it a command or a list.
const QUOTED_FILE_RE = new RegExp(String.raw`(?<![\p{L}\p{N}_}])(["'\x60])(${FILE_START}(?:(?!\1|[\s=,:;|]${FILE_START}).)*)\1(?![\p{L}\p{N}])`, "giu");
// Text before a slash that makes it the middle of a word, relative path, variable or pattern.
const MID_PATH_RE = /[\p{L}\p{N}_.~/\\%+$*?&#@…)\]}>-]/u;
// Without an extension, a slash command or a route looks the same. A number is a version, not a type.
const FILE_NAME_RE = /[^/\\]\.(?=\d*[a-z])[a-z0-9]{1,16}$/i;
// The host refuses any `..` segment.
const DOTDOT_RE = /(?:^|[\\/])\.{2,}(?:[\\/]|$)/;
// `:12`, `:12:4` or `#L12` after a path. The link covers it and carries the line.
const LINE_SUFFIX_RE = /(?::(\d{1,9})(?::\d+|-\d+)?|#L(\d{1,9})(?:C\d+)?(?:-L?\d+)?)$/;
// A bare name is a file only with one of these types: code, text, config and images.
const BARE_EXTENSIONS = new Set(("bash c cc cfg cjs conf cpp cs css csv gd gdshader gif go godot h hpp htm html ini java jpeg jpg js " +
  "json jsonl jsx kt lock log lua md mdx mjs nix php png py rb rs scss sh sql svelte svg swift toml tres ts tscn tsx txt " +
  "vue webp xml yaml yml zig zsh").split(" "));
// Products and code that look like a bare file name.
const NOT_FILES = new Set(("alpine.js babylon.js backbone.js chart.js d3.js ember.js express.js moment.js nest.js next.js node.js " +
  "nuxt.js p5.js phaser.js pixi.js react.js reveal.js solid.js three.js vue.js console.log logger.log math.log this.log " +
  "window.log bun.sh crates.rs docs.rs").split(" "));
// A web address without its scheme. Two letters name a country, save those that end folder names.
const DOMAIN_RE = /^(?:(?:[a-z0-9-]+\.)+(?:ai|app|co|com|dev|edu|gov|io|net|org|sh|(?!(?:gd|js|md|py|rs|ts)\/)[a-z]{2})|\d+(?:\.\d+){3})\//i;
// Parentheses belong to a word only around a whole folder, as in `app/(auth)/page.tsx`.
const WORD_RE = /(?:(?<![^\s/"'\x60])\([^\s()/]+\)(?=\/)|[^\s<>"'\x60|,;=()\u0000-\u001f\u007f-\u009f\u2500-\u257f])+/g;
const QUOTED_RE = /(?<![\p{L}\p{N}_}])(["'\x60])((?:(?!\1).)+)\1(?![\p{L}\p{N}_])/gu;
const OPEN_QUOTE_RE = /(?<![\p{L}\p{N}_}])(["'\x60])(?=\S)(?:(?!\1).)*$/u;
// A name goes on across these: `Bob's`, `(..)photo` and `My\\ Docs` before a word, `a.v2(old)/x` after one.
const GLUED_BEFORE_RE = /(?:\)|[\p{L}\p{N}]'|\\ )$/u;
const GLUED_AFTER_RE = /^\([^()\s]*\)(?:[/\\]|\.[a-z0-9])/i;
// Two names deep: a top folder such as `/home/` is shared by unrelated paths.
const DEEP_FOLDER_RE = /[^/\\:][/\\][^/\\]+[/\\]$/;
// Where a path starts from: the home folder, or its first two folders.
const PATH_START_RE = /^(?:~[/\\]|(?:[a-z]:)?[/\\](?:[^/\\]+[/\\]){2}|(?:[^/\\:~]+[/\\]){2})/i;
// An agent's own wrap leaves a few columns free at most.
const WRAP_SLACK = 8;
// The indent and gutter before a row's text, and the border after it.
const GUTTER_RE = /^[\s\u2500-\u259f\u23bf]*/;
const MARGIN_RE = /[\s\u2500-\u259f]*$/;

export type CompactRun =
  | [x: number, text: string]
  | [x: number, text: string, fg: number | null]
  | [x: number, text: string, fg: number | null, bg: number | null]
  | [x: number, text: string, fg: number | null, bg: number | null, flags: number]
  | [x: number, text: string, fg: number | null, bg: number | null, flags: number, width: 1 | 2];
type LinkTarget = [url: string] | [path: string, type: "file", line?: number];
/** Half-open column range [startCol, endCol) for a validated http/https URL or a file path on one visible row. */
export type LinkSpan = [startCol: number, endCol: number, ...target: LinkTarget];
type Row = { index: number; runs: CompactRun[]; links?: LinkSpan[] };
type Placement = [key: number, layer: number, z: number, x: number, y: number, w: number, h: number,
  srcX: number, srcY: number, srcW: number, srcH: number];
let nextImageKey = 1;

function imagePacket(key: number, { width, height, rgba }: GhosttyPixels) {
  if (width > 4096 || height > 4096) return;
  const raw = Buffer.from(rgba.buffer, rgba.byteOffset, rgba.byteLength);
  const compressed = deflateSync(raw);
  const payload = compressed.length < raw.length ? compressed : raw;
  if (28 + payload.length > 6 * 1024 * 1024) return;
  const packet = Buffer.allocUnsafe(28 + payload.length);
  [1, key, 0, 3, width, height, Number(payload === compressed)].forEach((n, i) => packet.writeUInt32LE(n, i * 4));
  payload.copy(packet, 28);
  return packet;
}

type Header = {
  images?: Placement[];
  agent_key: string; seq: number; cursor: EngineCursor; defaults?: ReturnType<typeof applyTheme>;
  mouse: boolean; alternate: boolean;
};
export type ScreenFrame =
  | (Header & { type: "desk.terminal.grid"; cols: number; rows: number; fixed?: true; runs: CompactRun[][]; links?: LinkSpan[][] })
  | (Header & { type: "desk.terminal.rows"; cols: number; rows: Row[] })
  | { type: "desk.terminal.status"; agent_key: string; message: string };

function sanitizeUrl(raw: string): string | null {
  if (!raw || raw.length > MAX_URL_LENGTH || UNSAFE_URL_CHARS_RE.test(raw)) return null;
  let parsed: URL;
  try {
    parsed = new URL(raw);
  } catch {
    return null;
  }
  if ((parsed.protocol !== "http:" && parsed.protocol !== "https:") || !parsed.hostname) return null;
  return raw.replace(/^[a-z]+:/i, parsed.protocol);
}

function fileTarget(raw: string): LinkTarget | null {
  const path = /^file:/i.test(raw) ? fileUriPath(raw) : raw;
  return isAbsolutePath(path) && !DOTDOT_RE.test(path) ? [path, "file"] : null;
}

function linkTarget(uri: string): LinkTarget | null {
  const url = sanitizeUrl(uri);
  return url ? [url] : fileTarget(uri);
}

function splitLine(text: string): [path: string, line: number] {
  const suffix = LINE_SUFFIX_RE.exec(text);
  return suffix ? [text.slice(0, suffix.index), Number(suffix[1] ?? suffix[2])] : [text, 0];
}

function atLine(target: LinkTarget | null, line: number): LinkTarget | null {
  return target && line ? [target[0], "file", line] : target;
}

function namedFile(text: string): LinkTarget | null {
  const [path, line] = splitLine(text);
  return FILE_NAME_RE.test(path) && !/[*?{}]/.test(path) ? atLine(fileTarget(path), line) : null;
}

/** A path relative to the pane's folder, or a bare name of a known type. `next` is the character after the word. */
function shortFile(text: string, next: string | undefined): LinkTarget | null {
  const [path, line] = splitLine(text);
  if (/^[-+#@~/!&^]|[:*?{}$\\…%]/.test(path) || DOTDOT_RE.test(path) || !FILE_NAME_RE.test(path) || !isFilePath(path)) return null;
  const known = path.includes("/") ? !DOMAIN_RE.test(path)
    : BARE_EXTENSIONS.has(path.slice(path.lastIndexOf(".") + 1).toLowerCase()) && !NOT_FILES.has(path.toLowerCase()) &&
      !(next === "(" && path === text);
  return known ? atLine([path, "file"], line) : null;
}

/**
 * Whether quoted text with spaces is one short name, not a command that names files: it has no flag or
 * whole path, and starts with a capital or with a folder.
 */
function isSpacedName(body: string): boolean {
  if (/(?:^|\s)(?:-|~?\/|[a-z]:[\\/]|file:)/i.test(body) || !FILE_NAME_RE.test(splitLine(body)[0])) return false;
  const first = body.split(/\s/)[0]!;
  return /^\p{Lu}/u.test(first) || /[/\\]/.test(first) && !FILE_NAME_RE.test(splitLine(first)[0]);
}

/** Drops a bracket that wraps the word, as in `[a.ts]`, but not one that names a route, as in `[id]/a.ts`. */
function unwrap(word: string): [skipped: number, text: string] {
  let skipped = 0, text = trimLinkMatch(word);
  while (/^[[{]/.test(text)) {
    const close = text[0] === "[" ? "]" : "}";
    const open = text.split(text[0]!).length - text.split(close).length;
    if (text.endsWith(close) && text.indexOf(close) === text.length - 1) text = trimLinkMatch(text.slice(1, -1));
    else if (open > 0) text = text.slice(1);
    else break;
    skipped++;
  }
  return [skipped, text];
}

/** The text of a row without its border, and the column where it ends. */
function rowEnd(row: EngineRowText | null, cols: number): { end: number; text: string } {
  let text = "";
  const ends: number[] = [];
  for (let col = 0; row && col < cols; col++) {
    const cell = cellText(row, col);
    text += cell;
    for (let k = 0; k < cell.length; k++) ends.push(col + row.widths[col]!);
  }
  text = text.replace(MARGIN_RE, "");
  return { end: ends[text.length - 1] ?? 0, text };
}

function cellText(row: EngineRowText, col: number): string {
  if (row.widths[col] === 0) return "";
  const code = row.codes[col]!;
  return row.graphemes.get(col) ?? (code ? String.fromCodePoint(code) : " ");
}

function namesFile(word: string): boolean {
  return FILE_NAME_RE.test(splitLine(trimLinkMatch(word))[0]);
}

/** Whether the path on a row plainly ends with it. Its spelling can't tell: `conf.d` is a folder. */
function endsPath(word: string, next: string): boolean {
  if (splitLine(word)[1] || /[,;:!?>"'\x60]$/.test(word)) return true;
  // A full stop or a bracket is part of a name such as `app.` + `config.ts` or `[id]`.
  if (/\w\.$/.test(word) && /^(?:[~/\\]|[a-z]:)/i.test(next)) return true;
  const close = word.at(-1)!, open = "([{"[")]}".indexOf(close)];
  // A bracket that closes one around the whole word, or one opened before it.
  if (open && (word.split(close).length > word.split(open).length ||
      word[0] === open && !word.slice(1, -1).includes(close))) return true;
  // The next row starts over from the same place, which the rest of a path never does.
  const path = word.replace(/^[("'\x60[{<]+/, "");
  const folder = /^.*[/\\]/.exec(path)?.[0];
  if (folder && DEEP_FOLDER_RE.test(folder) && next.startsWith(folder)) return true;
  // Across folders, both must name a file: a backup's folder wraps before a copy of its own start.
  const start = PATH_START_RE.exec(path)?.[0];
  return !!start && next.startsWith(start) && namesFile(path) && namesFile(/^\S*/.exec(next)![0]);
}

/**
 * Whether an agent's own line break cut a path between these rows: the upper one runs to the right
 * edge without ending its path or inside a quote, and the lower one goes on, indented, like a path.
 * Rows alone can't prove the join. Returns the open quote, "" without one, or null when nothing is cut.
 */
function cutsPath(above: EngineRowText | null, below: EngineRowText | null, cols: number): string | null {
  const { end, text } = rowEnd(above, cols);
  if (end < cols - WRAP_SLACK) return null;
  let next = "";
  for (let col = 0; below && col < cols; col++) next += cellText(below, col);
  const indent = GUTTER_RE.exec(next)![0].length;
  if (!indent) return null;
  next = next.slice(indent);
  const quote = OPEN_QUOTE_RE.exec(text)?.[1];
  const close = quote ? next.indexOf(quote) : -1;
  if (close >= 0 && /[/\\]|\.[\p{L}\p{N}]/u.test(next.slice(0, close))) return quote!;
  if (!/^\S*(?:[/\\]|\.[\p{L}\p{N}])/u.test(next)) return null;
  const word = /\S*$/.exec(text)![0];
  // One unbroken piece that fills an indented row goes on from the row before.
  const lead = GUTTER_RE.exec(text)![0].length;
  const filled = lead > 0 && lead + word.length === text.length;
  return word && (filled || /[/\\]/.test(word)) && !endsPath(word, next) ? "" : null;
}

function trimLinkMatch(raw: string): string {
  let url = raw;
  while (url.length > 0) {
    const last = url[url.length - 1]!;
    if (last === "." || last === "," || last === ";" || last === ":" || last === "!" ||
        last === "?" || last === "'" || last === '"' || last === "`" || last === ">") {
      url = url.slice(0, -1);
      continue;
    }
    if (last === ")" || last === "]" || last === "}") {
      const open = last === ")" ? "(" : last === "]" ? "[" : "{";
      let opens = 0, closes = 0;
      for (let i = 0; i < url.length; i++) {
        if (url[i] === open) opens++;
        else if (url[i] === last) closes++;
      }
      if (closes > opens) {
        url = url.slice(0, -1);
        continue;
      }
    }
    break;
  }
  return url;
}

function linksEqual(a: LinkSpan[] | undefined, b: LinkSpan[]): boolean {
  if (!a) return b.length === 0;
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    const la = a[i]!, lb = b[i]!;
    if (la.length !== lb.length || la.some((value, j) => value !== lb[j])) return false;
  }
  return true;
}

function extractLogicalLineLinks(
  visibleRows: number[],
  getRow: (y: number) => EngineRowText | null,
  cols: number,
  out: Map<number, LinkSpan[]>,
): void {
  // Read on past the screen's edges, as far as a link can reach. Cut there, one names something else.
  const rowIndices = visibleRows.slice();
  const reach = Math.ceil(MAX_URL_LENGTH / cols);
  for (let n = 0; n < reach && getRow(rowIndices[0]!)?.continues; n++) rowIndices.unshift(rowIndices[0]! - 1);
  for (let n = 0; n < reach && getRow(rowIndices.at(-1)! + 1)?.continues; n++) rowIndices.push(rowIndices.at(-1)! + 1);
  const oscOwned = new Map<number, Uint8Array>();
  let lineText = "";
  const charRow: number[] = [];
  const charCol: number[] = [];
  const charWidth: number[] = [];

  for (const y of rowIndices) {
    const spans: LinkSpan[] = [];
    out.set(y, spans);
    const rt = getRow(y);
    if (!rt) continue;

    // 1. OSC 8 hyperlinks take precedence over plain-text matches.
    const owned = new Uint8Array(cols);
    oscOwned.set(y, owned);
    let curStart = -1;
    let curEnd = -1;
    let curTarget: LinkTarget | null = null;
    const flushOsc = () => {
      if (curTarget) {
        spans.push([curStart, curEnd, ...curTarget]);
        curStart = -1;
        curEnd = -1;
        curTarget = null;
      }
    };
    if (rt.hyperlinks.size > 0) {
      for (let col = 0; col < cols; col++) {
        const rawUri = rt.hyperlinks.get(col);
        if (rawUri === undefined) {
          flushOsc();
          continue;
        }
        owned[col] = 1;
        const w = rt.widths[col] === 2 ? Math.min(2, cols - col) : 1;
        if (w === 2) owned[col + 1] = 1;
        const target = linkTarget(rawUri);
        if (!target) {
          flushOsc();
          continue;
        }
        const nextEnd = col + w;
        if (curTarget?.[0] === target[0] && col <= curEnd) {
          if (nextEnd > curEnd) curEnd = nextEnd;
        } else {
          flushOsc();
          curStart = col;
          curEnd = nextEnd;
          curTarget = target;
        }
      }
      flushOsc();
    }

    // Build logical line text and cell mapping across soft-wrapped rows.
    for (let col = 0; col < cols; col++) {
      const w = rt.widths[col]!;
      const text = cellText(rt, col);
      for (let k = 0; k < text.length; k++) {
        charRow.push(y);
        charCol.push(col);
        charWidth.push(w);
      }
      lineText += text;
    }
  }

  function addLink(startIdx: number, text: string, target: LinkTarget) {
    const endIdx = startIdx + text.length;
    for (let i = startIdx; i < endIdx; i++) {
      const c = charCol[i]!;
      const owned = oscOwned.get(charRow[i]!);
      if (owned && (owned[c] || (charWidth[i] === 2 && c + 1 < cols && owned[c + 1]))) return;
    }
    let segRow = -1;
    let segStart = -1;
    let segEnd = -1;
    const flushSeg = () => {
      if (segRow >= 0 && segEnd > segStart) out.get(segRow)!.push([segStart, segEnd, ...target]);
    };
    for (let i = startIdx; i < endIdx; i++) {
      const r = charRow[i]!;
      const c = charCol[i]!;
      const nextEnd = Math.min(cols, c + charWidth[i]!);
      if (segRow === r && c <= segEnd) {
        if (nextEnd > segEnd) segEnd = nextEnd;
      } else {
        flushSeg();
        segRow = r;
        segStart = c;
        segEnd = nextEnd;
      }
    }
    flushSeg();
  }

  // 2. Plain-text http:// and https:// URLs across the joined logical line.
  for (const match of lineText.matchAll(URL_RE)) {
    if (match.index > 0 && /[A-Za-z0-9]/.test(lineText[match.index - 1]!)) continue;
    const text = trimLinkMatch(match[0]);
    const url = sanitizeUrl(text);
    if (url) addLink(match.index, text, [url]);
  }

  // 3. Plain-text files. Blank the URLs first, so that their paths never count.
  let rest = lineText.replace(URL_RE, url => " ".repeat(url.length));
  const blank = (start: number, length: number) =>
    rest = rest.slice(0, start) + " ".repeat(length) + rest.slice(start + length);
  // Neither piece of a path that an agent wrapped itself names a file.
  const first = rowIndices[0]!, last = rowIndices.at(-1)!;
  const cutAbove = cutsPath(getRow(first - 1), getRow(first), cols);
  if (cutAbove !== null) {
    const top = lineText.slice(0, charRow.lastIndexOf(first) + 1);
    const indent = GUTTER_RE.exec(top)![0].length;
    blank(indent, cutAbove ? top.indexOf(cutAbove, indent) + 1 - indent : /^\S*/.exec(top.slice(indent))![0].length);
  }
  const cutBelow = cutsPath(getRow(last), getRow(last + 1), cols);
  if (cutBelow !== null) {
    const text = lineText.replace(MARGIN_RE, "");
    const start = cutBelow ? text.lastIndexOf(cutBelow) : text.length - /\S*$/.exec(text)![0].length;
    blank(start, text.length - start);
  }
  rest = rest.replace(QUOTED_FILE_RE, (quoted: string, _quote, body: string, at: number) => {
    const target = namedFile(body);
    if (target) addLink(at + 1, body, target);
    // With a space in it, a part would name another file.
    return target || /\s/.test(body) ? " ".repeat(quoted.length) : quoted;
  });
  // Quoted text with spaces may be one name: link it whole, or none of its short paths.
  const spaced: [start: number, length: number][] = [];
  rest = rest.replace(QUOTED_RE, (quoted: string, _quote, body: string, at: number) => {
    if (!/\s/.test(body)) return quoted;
    const target = isSpacedName(body) ? shortFile(body, undefined) : null;
    if (!target) {
      spaced.push([at + 1, body.length]);
      return quoted;
    }
    addLink(at + 1, body, target);
    return " ".repeat(quoted.length);
  });
  for (const match of rest.matchAll(FILE_RE)) {
    if (match.index > 0 && MID_PATH_RE.test(rest[match.index - 1]!)) continue;
    const after = rest.slice(match.index + match[0].length);
    const text = trimLinkMatch(match[0] + /^(?::\d+(?::\d+|-\d+)?)?/.exec(after)![0]);
    const target = namedFile(text);
    if (target && !GLUED_AFTER_RE.test(rest.slice(match.index + text.length))) addLink(match.index, text, target);
  }
  for (const [start, length] of spaced) blank(start, length);
  // Absolute paths fail here by their first character, so none is linked twice.
  for (const match of rest.matchAll(WORD_RE)) {
    const [skipped, text] = unwrap(match[0]);
    const at = match.index + skipped;
    const target = shortFile(text, rest[at + text.length]);
    if (target && !GLUED_BEFORE_RE.test(rest.slice(0, at)) && !GLUED_AFTER_RE.test(rest.slice(at + text.length))) {
      addLink(at, text, target);
    }
  }

  for (const y of rowIndices) {
    const spans = out.get(y)!;
    if (spans.length > 1) spans.sort((a, b) => a[0] - b[0]);
  }
}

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

function compactRunsEqual(a: CompactRun[], b: CompactRun[]): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    const ra = a[i]!, rb = b[i]!;
    if (ra.length !== rb.length) return false;
    for (let j = 0; j < ra.length; j++) if (ra[j] !== rb[j]) return false;
  }
  return true;
}

function cursorEqual(a: EngineCursor, b: EngineCursor): boolean {
  return a.visible === b.visible && (!a.visible ||
    (a.x === b.x && a.y === b.y && a.style === b.style && a.blinking === b.blinking && a.wideTail === b.wideTail));
}

function defaultsEqual(a?: Header["defaults"], b?: Header["defaults"]): boolean {
  return a === b || (Boolean(a && b) && a!.fg === b!.fg && a!.bg === b!.bg && a!.cursor === b!.cursor);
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
  private fixed = false;
  private seq = 0;
  private snapshot?: Extract<ScreenFrame, { type: "desk.terminal.grid" }>;
  private parked = false;
  // True once repaint() sent the cached snapshot and the viewer is still showing it.
  private paintedSnapshot = false;
  // The viewer still shows a parked picture that a blank replay prefix must not erase.
  private stale = false;
  private full = true;
  private uploaded = new Map<number, { generation: number; key: number }>();
  private lastImages: Placement[] = [];
  private pendingImages: GhosttyImage[] | null = null;
  private resizeApc = false;
  private previous: GhosttyRun[][] = [];
  private previousLinks: LinkSpan[][] = [];
  private previousContinues: boolean[] = [];
  private lastViewportTop = 0;
  private timer?: ReturnType<typeof setTimeout>;
  private hold?: ReturnType<typeof setTimeout>;
  private waiting?: ReturnType<typeof setTimeout>;
  private staleTimer?: ReturnType<typeof setTimeout>;
  onFirstGrid?: () => void;
  private next = 0;
  private resizeDeadline = 0;
  private resizeSawLive = false;
  private resizePendingPaint = false;
  private vtState: VtState = "ground";
  private csiNumeric = false;
  private csiSgr = false;
  private csiParam = 0;
  private escCharset = false;
  private lastPrintedNonSpace = false;
  private pendingBytes = 0;
  private wasBlocked = false;
  private lastMouse = false;
  private lastAlternate = false;
  private encoder = new TextEncoder();
  private decoder = new TextDecoder();

  constructor(private agent_key: string, private send: (frame: ScreenFrame) => void, private blocked = () => false,
    private theme = localTheme(), private binary: (packet: Buffer) => void = () => {},
    private nextSeq = () => ++this.seq) {}

  // The last complete IPC picture survives both a pending flush and a new
  // attach. Replaying it never runs the live grid callback.
  park() {
    this.pause();
    this.parked = true;
    this.paintedSnapshot = false;
    this.onFirstGrid = undefined;
  }

  repaint() {
    if (!this.snapshot) return;
    this.send({ ...this.snapshot, seq: this.nextSeq() });
    this.paintedSnapshot = true;
  }

  private armResize() {
    this.resizeApc = false;
    const now = performance.now();
    this.resizeDeadline = now + RESIZE_MAX_WAIT_MS;
    this.resizeSawLive = false;
    this.resizePendingPaint = false;
    this.next = Math.max(this.next, now + RESIZE_NO_REDRAW_MS);
    clearTimeout(this.timer);
    this.timer = undefined;
  }

  geometry(cols: number, rows: number, fixed = false, resized = false) {
    if (this.parked) {
      // Rebuild scrollback from the new replay, without clearing the viewer.
      this.reset();
      this.parked = false;
      this.stale = !!this.snapshot;
    }
    if (!Number.isInteger(cols) || !Number.isInteger(rows) || cols < 1 || rows < 1 ||
        cols > 1000 || rows > 500 || cols * rows > 50000) throw Error("Unsupported grid");
    if (this.engine) {
      const changed = cols !== this.cols || rows !== this.rows;
      const hadTimer = this.timer !== undefined;
      if (changed) {
        this.engine.resize(cols, rows, CELL_W, CELL_H);
        this.armResize();
      } else if (fixed === this.fixed) return;
      if (!this.waiting || hadTimer) this.schedule();
    } else {
      this.engine = newEngine(cols, rows, held => {
        // Match Ovis's synchronized-output limit even if no more bytes arrive.
        clearTimeout(this.hold);
        if (held) this.hold = setTimeout(() => {
          this.engine?.releaseHold();
          this.schedule();
        }, 1000);
      });
      if (resized) this.armResize();
    }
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
        if (this.snapshot) return;
        this.send({ type: "desk.terminal.status", agent_key: this.agent_key, message: "Waiting for terminal output" });
      }, 1200);
    }
    this.cols = cols;
    this.rows = rows;
    this.fixed = fixed;
    this.full = true;
  }

  private stepVt(code: number): "break" | "esc_part" | "glyph" | "space" | "inline" | "repeat" {
    if (code === 0x1b) { this.vtState = "esc"; return "esc_part"; }
    if (code === 0x18 || code === 0x1a) { this.vtState = "ground"; return "break"; }
    if (code >= 0x80 && code <= 0x9f) return "break";
    switch (this.vtState) {
      case "ground":
        if (code === 0x20) { this.lastPrintedNonSpace = false; return "space"; }
        if (code > 0x20 && code !== 0x7f) { this.lastPrintedNonSpace = true; return "glyph"; }
        return "break";
      case "esc":
        if (code < 0x20 || code === 0x7f) return "break";
        if (code === 0x5b) {
          this.vtState = "csi";
          this.csiNumeric = true;
          this.csiSgr = true;
          this.csiParam = 0;
          return "esc_part";
        }
        if (code >= 0x28 && code <= 0x2b) {
          this.vtState = "esc_intermediate";
          this.escCharset = true;
          return "esc_part";
        }
        if (code === 0x63) this.lastPrintedNonSpace = false;
        if (code <= 0x2f) {
          this.vtState = "esc_intermediate";
          this.escCharset = false;
        } else if (code === 0x5d) this.vtState = "osc";
        else if (code === 0x50 || code === 0x58 || code === 0x5e || code === 0x5f) this.vtState = "st_string";
        else if (code <= 0x7e) this.vtState = "ground";
        return "break";
      case "esc_intermediate":
        if (code < 0x20 || code === 0x7f) return "break";
        if (code <= 0x2f) {
          this.escCharset = false;
          return "break";
        }
        if (code >= 0x30 && code <= 0x7e) {
          this.vtState = "ground";
          return this.escCharset ? "inline" : "break";
        }
        return "break";
      case "csi":
        if (code < 0x20 || code === 0x7f) return "break";
        if (code >= 0x30 && code <= 0x39) {
          this.csiParam = Math.min(this.csiParam * 10 + (code - 0x30), 65535);
          return "esc_part";
        }
        if (code === 0x3b || code === 0x3a) {
          this.csiNumeric = false;
          return "esc_part";
        }
        if (code >= 0x40 && code <= 0x7e) {
          this.vtState = "ground";
          if (code === 0x62 && this.csiNumeric && this.lastPrintedNonSpace) return "repeat";
          if (code === 0x6d && this.csiSgr) return "inline";
          return "break";
        }
        if (code >= 0x20 && code <= 0x3f) {
          this.csiNumeric = false;
          this.csiSgr = false;
          return "esc_part";
        }
        return "break";
      case "osc":
        if (code === 0x07) this.vtState = "ground";
        return "break";
      case "st_string":
        return "break";
    }
  }

  private writePaintSegment(seg: string, maxCols: number): boolean {
    const engine = this.engine!;
    const histBefore = engine.history();
    const curBefore = engine.screenCursor();
    const rowsToSnap = curBefore.x + maxCols < this.cols
      ? 1
      : Math.min(this.rows - curBefore.y, Math.ceil((curBefore.x + maxCols) / this.cols) + 1);
    const beforeRows = new Map<number, EngineCell[] | null>();
    for (let dy = 0; dy < rowsToSnap; dy++) {
      const y = curBefore.y + dy;
      beforeRows.set(y, engine.rowCells(histBefore.scrollback + y));
    }
    engine.write(this.encoder.encode(seg));
    const histAfter = engine.history();
    const curAfter = engine.screenCursor();
    const scrolled = histAfter.scrollback - histBefore.scrollback;
    if (scrolled > 0) {
      if (histAfter.total <= histBefore.total) return true;
      for (let y = curBefore.y; y < this.rows; y++) {
        if (rowPaintedVisibleCell(beforeRows.get(y) ?? null, engine.rowCells(histBefore.scrollback + y))) return true;
      }
      for (let keptY = histBefore.scrollback + this.rows; keptY <= histAfter.scrollback + curAfter.y; keptY++) {
        if (rowPaintedVisibleCell(null, engine.rowCells(keptY))) return true;
      }
      return false;
    }
    if (curAfter.y < curBefore.y || (curAfter.y === curBefore.y && curAfter.x < curBefore.x)) {
      return true;
    }
    for (let y = curBefore.y; y <= curAfter.y; y++) {
      if (rowPaintedVisibleCell(beforeRows.get(y) ?? null, engine.rowCells(histAfter.scrollback + y))) return true;
    }
    return false;
  }

  private writeAndTrackPaint(data: string): void {
    const engine = this.engine!;
    let ctrlStart = 0;
    let escStart = 0;
    let inPaint = false;
    let paintStart = 0;
    let lastNonSpaceEnd = 0;
    let paintMaxCols = 0;
    let pendingSpaces = 0;
    const painted = () => {
      this.resizePendingPaint = true;
    };
    const finishEarly = (writeFrom: number, vtFrom: number) => {
      painted();
      for (let j = vtFrom; j < data.length; j++) this.stepVt(data.charCodeAt(j));
      if (writeFrom < data.length) engine.write(this.encoder.encode(data.slice(writeFrom)));
    };
    for (let i = 0; i < data.length; i++) {
      const code = data.charCodeAt(i);
      if (code === 0x1b) escStart = i;
      if (this.vtState === "esc" && code === 0x5f) this.resizeApc = true;
      const kind = this.stepVt(code);
      if (kind === "glyph") {
        if (!inPaint) {
          if (i > ctrlStart) engine.write(this.encoder.encode(data.slice(ctrlStart, i)));
          inPaint = true;
          paintStart = i;
          lastNonSpaceEnd = i + 1;
          paintMaxCols = code >= 0xa0 ? 2 : 1;
          pendingSpaces = 0;
        } else {
          paintMaxCols += pendingSpaces + (code >= 0xa0 ? 2 : 1);
          pendingSpaces = 0;
          lastNonSpaceEnd = i + 1;
        }
        continue;
      }
      if (kind === "space") {
        if (inPaint) pendingSpaces++;
        continue;
      }
      if (kind === "inline" || kind === "esc_part") continue;
      if (kind === "repeat") {
        // Flush any active paint run and preceding controls separately before snapshotting rows for CSI b.
        if (inPaint) {
          if (this.writePaintSegment(data.slice(paintStart, lastNonSpaceEnd), paintMaxCols)) {
            finishEarly(lastNonSpaceEnd, i + 1);
            return;
          }
          ctrlStart = lastNonSpaceEnd;
          inPaint = false;
        }
        const repStart = Math.max(ctrlStart, escStart);
        if (repStart > ctrlStart) engine.write(this.encoder.encode(data.slice(ctrlStart, repStart)));
        if (this.writePaintSegment(data.slice(repStart, i + 1), Math.max(1, this.csiParam) * 2)) {
          finishEarly(i + 1, i + 1);
          return;
        }
        ctrlStart = i + 1;
        escStart = i + 1;
        continue;
      }
      // Non-inline control ("break"): close any active paint run before applying trailing spaces and this control.
      if (inPaint) {
        if (this.writePaintSegment(data.slice(paintStart, lastNonSpaceEnd), paintMaxCols)) {
          finishEarly(lastNonSpaceEnd, i + 1);
          return;
        }
        engine.write(this.encoder.encode(data.slice(lastNonSpaceEnd, i + 1)));
        inPaint = false;
        ctrlStart = i + 1;
      }
    }
    if (inPaint) {
      if (this.writePaintSegment(data.slice(paintStart, lastNonSpaceEnd), paintMaxCols)) painted();
      if (lastNonSpaceEnd < data.length) engine.write(this.encoder.encode(data.slice(lastNonSpaceEnd)));
    } else if (ctrlStart < data.length) {
      engine.write(this.encoder.encode(data.slice(ctrlStart)));
    }
  }

  parse(data: string, replay = false) {
    const encoded = this.encoder.encode(data);
    this.pendingBytes += encoded.length;
    const engine = this.engine!;
    if (replay) this.resizePendingPaint = false;
    if (this.stale) this.staleTimer ??= setTimeout(() => {
      this.stale = false;
      this.schedule();
    }, STALE_BLANK_MS);
    const trackLive = this.full && this.resizeDeadline > 0 && !replay && !this.resizeSawLive && !this.resizePendingPaint;
    // Compare only printable-glyph segments against the live grid so erases, scrolls, and unchanged rewrites keep holding.
    if (trackLive) {
      this.writeAndTrackPaint(data);
      if (this.resizeApc && this.vtState === "ground" && !engine.syncOutput()) {
        this.resizeApc = false;
        // Refresh consumes the placement generation. Keep it for the resized grid.
        const placed = engine.refreshPlacedImages();
        if (placed !== null) {
          this.pendingImages = placed;
          this.resizePendingPaint = true;
        }
      }
    } else {
      for (let i = 0; i < data.length; i++) this.stepVt(data.charCodeAt(i));
      engine.write(encoded);
    }
    if (this.full && this.resizeDeadline > 0 && !replay) {
      const livePaint = this.resizeSawLive || (this.resizePendingPaint && !engine.syncOutput());
      if (livePaint) {
        this.resizePendingPaint = false;
        const settled = Math.min(performance.now() + RESIZE_SETTLE_MS, this.resizeDeadline);
        if (!this.resizeSawLive || settled > this.next) {
          this.resizeSawLive = true;
          this.next = settled;
          clearTimeout(this.timer);
          this.timer = undefined;
        }
      }
    }
    this.schedule();
  }

  scroll(lines: number) {
    if (this.parked || !this.engine || !Number.isSafeInteger(lines) || this.engine.alternate()) return;
    const { scrollback, viewportTop } = this.engine.history();
    const offset = lines ? Math.max(0, Math.min(scrollback, scrollback - viewportTop + lines)) : 0;
    if (offset === scrollback - viewportTop) return;
    this.engine.scrollFromBottom(offset);
    this.schedule();
  }

  encode({ key, text, shift, ctrl, alt }: Pick<TerminalKey, "key" | "text" | "shift" | "ctrl" | "alt">, agentKind?: string | null) {
    if (!this.engine) return;
    if (key === "") return ctrl || alt || insertTextProblem(text) || /[\u2028\u2029]/.test(text) ? undefined : text;
    if (text !== "") return;
    // Ovis terminalTyping.ts overrides the terminal encoder for agent newlines and word erase.
    if (key === "Enter" && !ctrl && !alt) {
      if (!shift) return "\r";
      // Pi treats ESC CR as submit. CSI u keeps the newline editable.
      return agentKind === "pi" ? "\x1b[13;2u" : "\x1b\r";
    }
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
    this.reset();
    this.snapshot = undefined;
    this.paintedSnapshot = false;
    if (!this.parked || message) this.send({ type: "desk.terminal.status", agent_key: this.agent_key, message: message ?? "" });
  }

  private pause() {
    clearInterval(this.themeTimer);
    clearTimeout(this.waiting);
    clearTimeout(this.hold);
    clearTimeout(this.timer);
    clearTimeout(this.staleTimer);
    this.waiting = this.hold = this.timer = this.themeTimer = this.staleTimer = undefined;
  }

  private reset() {
    this.pause();
    this.stale = false;
    this.cols = 0;
    this.next = 0;
    this.resizeDeadline = 0;
    this.resizeSawLive = false;
    this.resizePendingPaint = false;
    this.vtState = "ground";
    this.csiNumeric = false;
    this.csiSgr = false;
    this.csiParam = 0;
    this.escCharset = false;
    this.lastPrintedNonSpace = false;
    this.pendingBytes = 0;
    this.wasBlocked = false;
    this.lastMouse = false;
    this.lastAlternate = false;
    this.engine?.dispose();
    this.engine = undefined;
    this.uploaded.clear();
    this.lastImages = [];
    this.pendingImages = null;
    this.previous = [];
    this.previousLinks = [];
    this.previousContinues = [];
    this.lastViewportTop = 0;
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

  private flushImages() {
    const engine = this.engine!;
    const placed = engine.placedImages() ?? this.pendingImages;
    this.pendingImages = null;
    if (!placed) return this.full && this.lastImages.length ? this.lastImages : undefined;
    const images: Placement[] = [];
    const visible = new Set<number>();
    for (const p of placed) {
      visible.add(p.id);
      let upload = this.uploaded.get(p.id);
      if (upload?.generation !== p.generation) {
        const pixels = engine.imagePixels(p.id);
        if (!pixels) continue;
        const key = nextImageKey++ >>> 0;
        const packet = imagePacket(key, pixels);
        if (packet) this.binary(packet);
        // Remember oversized generations too, so scrolling doesn't recompress them.
        upload = { generation: p.generation, key: packet ? key : -1 };
        this.uploaded.set(p.id, upload);
      }
      if (upload.key < 0) continue;
      const s = p.source;
      images.push([upload.key, p.layer, p.z, p.col + p.offsetX / CELL_W, p.row + p.offsetY / CELL_H,
        p.width / CELL_W, p.height / CELL_H, s.x, s.y, s.width, s.height]);
    }
    for (const id of this.uploaded.keys()) if (!visible.has(id)) this.uploaded.delete(id);
    this.lastImages = images.sort((a, b) => a[1] - b[1] || a[2] - b[2]);
    return this.full && !images.length ? undefined : images;
  }

  private flush() {
    const { engine, cols, rows, agent_key } = this;
    if (!engine || engine.syncOutput()) return;
    if (this.stale) {
      const { viewportTop } = engine.history();
      for (let y = 0; y < rows && this.stale; y++) {
        if (engine.rowCells(viewportTop + y)?.some(c => c.text !== "" && c.text !== " ")) this.stale = false;
      }
      if (this.stale) return;
    }
    const bytes = this.pendingBytes;
    const wasBlocked = this.wasBlocked;
    this.pendingBytes = 0;
    this.wasBlocked = false;
    const mouse = engine.mouseMode() !== "none";
    const alternate = engine.alternate();
    if (this.full) {
      const grid: CompactRun[][] = Array.from({ length: rows }, () => []);
      this.previous = Array.from({ length: rows }, () => []);
      engine.frameAll((index, runs) => {
        this.previous[index] = runs;
        grid[index] = encodeRuns(runs);
      });
      const { viewportTop } = engine.history();
      const rowTexts = new Map<number, EngineRowText | null>();
      const getRow = (y: number) => {
        if (!rowTexts.has(y)) rowTexts.set(y, engine.rowText(viewportTop + y));
        return rowTexts.get(y)!;
      };
      const extracted = new Map<number, LinkSpan[]>();
      this.previousContinues = Array.from({ length: rows }, () => false);
      let group: number[] = [];
      for (let y = 0; y < rows; y++) {
        const cont = getRow(y)?.continues ?? false;
        this.previousContinues[y] = cont;
        if (!cont && group.length > 0) {
          extractLogicalLineLinks(group, getRow, cols, extracted);
          group = [];
        }
        group.push(y);
      }
      if (group.length > 0) extractLogicalLineLinks(group, getRow, cols, extracted);
      const gridLinks: LinkSpan[][] = Array.from({ length: rows }, (_, y) => extracted.get(y) ?? []);
      this.previousLinks = gridLinks;
      this.lastViewportTop = viewportTop;
      const hasLinks = gridLinks.some(rowLinks => rowLinks.length > 0);
      this.lastMouse = mouse;
      this.lastAlternate = alternate;
      const cursor = engine.cursorState();
      this.next = performance.now() + 1000 / 30;
      this.resizeDeadline = 0;
      this.resizeSawLive = false;
      this.resizePendingPaint = false;
      const prev = this.paintedSnapshot ? this.snapshot : undefined;
      this.paintedSnapshot = false;
      const images = this.flushImages();
      const reuse = prev && prev.cols === cols && prev.rows === rows &&
        Boolean(prev.fixed) === this.fixed && defaultsEqual(prev.defaults, this.defaults) && !images;
      if (reuse) {
        const dirty: Row[] = [];
        for (let y = 0; y < rows; y++) {
          const nextRuns = grid[y]!;
          const nextLinks = gridLinks[y]!;
          if (!compactRunsEqual(prev.runs[y] ?? [], nextRuns) || !linksEqual(prev.links?.[y] ?? [], nextLinks)) {
            dirty.push(nextLinks.length > 0 ? { index: y, runs: nextRuns, links: nextLinks } : { index: y, runs: nextRuns });
          }
        }
        const changed = dirty.length > 0 || !cursorEqual(prev.cursor, cursor) ||
          prev.mouse !== mouse || prev.alternate !== alternate;
        if (changed) {
          const header = { agent_key, seq: this.nextSeq(), cursor, defaults: this.defaults, mouse, alternate };
          this.snapshot = { ...header, type: "desk.terminal.grid", cols, rows, runs: grid,
            ...(this.fixed ? { fixed: true } : {}), ...(hasLinks ? { links: gridLinks.slice() } : {}) };
          this.send({ ...header, type: "desk.terminal.rows", cols, rows: dirty });
        }
      } else {
        const header = { agent_key, seq: this.nextSeq(), cursor, defaults: this.defaults, mouse, alternate };
        // Cached paint is text only: the game drops a desk's image textures once
        // another desk shows, and the live replay uploads them again.
        this.snapshot = { ...header, type: "desk.terminal.grid", cols, rows, runs: grid,
          ...(this.fixed ? { fixed: true } : {}), ...(hasLinks ? { links: gridLinks.slice() } : {}) };
        this.send({ ...this.snapshot, ...(images && { images }) });
      }
      this.full = false;
    } else {
      const dirty: Row[] = [];
      const visited = new Map<number, GhosttyRun[]>();
      const changed = engine.frame((index, runs) => {
        visited.set(index, runs);
      });
      const { viewportTop } = engine.history();
      // The last row's link can change below the screen, with no visible row changed.
      const need = new Set([rows - 1]);
      if (viewportTop !== this.lastViewportTop) {
        for (let y = 0; y < rows; y++) need.add(y);
      } else {
        // A neighbour's link depends on whether this row cuts its path in two.
        for (const y of visited.keys()) {
          need.add(y);
          if (y > 0) need.add(y - 1);
          if (y + 1 < rows) need.add(y + 1);
        }
      }
      if (need.size > 0) {
        const rowTexts = new Map<number, EngineRowText | null>();
        const getRow = (y: number) => {
          if (!rowTexts.has(y)) rowTexts.set(y, engine.rowText(viewportTop + y));
          return rowTexts.get(y)!;
        };
        for (const seed of Array.from(need)) {
          let cur = seed;
          while (cur > 0 && getRow(cur)?.continues) {
            cur--;
            need.add(cur);
          }
          let next = seed + 1;
          while (next < rows && getRow(next)?.continues) {
            need.add(next);
            next++;
          }
        }
        const sortedNeed = Array.from(need).sort((a, b) => a - b);
        const extracted = new Map<number, LinkSpan[]>();
        let group: number[] = [];
        for (const y of sortedNeed) {
          const cont = getRow(y)?.continues ?? false;
          this.previousContinues[y] = cont;
          if (group.length > 0 && (!cont || y !== group[group.length - 1]! + 1)) {
            extractLogicalLineLinks(group, getRow, cols, extracted);
            group = [];
          }
          group.push(y);
        }
        if (group.length > 0) extractLogicalLineLinks(group, getRow, cols, extracted);

        for (const y of sortedNeed) {
          const nextRuns = visited.get(y);
          const runsChanged = nextRuns !== undefined && !runsEqual(this.previous[y], nextRuns);
          const nextLinks = extracted.get(y) ?? [];
          const linksChanged = !linksEqual(this.previousLinks[y], nextLinks);
          if (!runsChanged && !linksChanged) continue;
          if (nextRuns !== undefined) this.previous[y] = nextRuns;
          this.previousLinks[y] = nextLinks;
          const runs = encodeRuns(this.previous[y] ?? []);
          dirty.push(nextLinks.length > 0 ? { index: y, runs, links: nextLinks } : { index: y, runs });
        }
      }
      this.lastViewportTop = viewportTop;
      const images = this.flushImages();
      if (!images && !changed && dirty.length === 0 && mouse === this.lastMouse && alternate === this.lastAlternate) return;
      this.lastMouse = mouse;
      this.lastAlternate = alternate;
      const header = { agent_key, seq: this.nextSeq(), cursor: engine.cursorState(), defaults: this.defaults, mouse, alternate };
      const runs = this.snapshot!.runs.slice();
      for (const row of dirty) runs[row.index] = row.runs;
      this.snapshot = { ...this.snapshot!, ...header, runs,
        links: this.previousLinks.some(row => row.length) ? this.previousLinks.slice() : undefined };
      const interactive = !wasBlocked && dirty.length <= INTERACTIVE_MAX_ROWS && bytes <= INTERACTIVE_MAX_BYTES;
      this.next = performance.now() + 1000 / (interactive ? 60 : 30);
      this.send({ ...header, type: "desk.terminal.rows", cols, rows: dirty, ...(images && { images }) });
    }
    if (this.waiting) {
      clearTimeout(this.waiting);
      this.waiting = undefined;
      this.onFirstGrid?.();
    }
  }
}
