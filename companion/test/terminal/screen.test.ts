import { expect, test } from "bun:test";
import assert from "node:assert/strict";
import { inflateSync } from "node:zlib";
import { TerminalScreen, type CompactRun, type ScreenFrame } from "../../src/terminal/screen";

type DecodedCell = { text: string; width: number; fg: number | null; bg: number | null; flags: number };
const blankCell = (): DecodedCell => ({ text: "", width: 1, fg: null, bg: null, flags: 0 });

function decodeRow(cols: number, runs: CompactRun[]): DecodedCell[] {
  const cells = Array.from({ length: cols }, blankCell);
  for (const run of runs) {
    const [x, text, fg = null, bg = null, flags = 0, w = 0] = run;
    if (w > 0) {
      cells[x] = { text, width: w, fg, bg, flags };
      if (w === 2 && x + 1 < cols) cells[x + 1] = { ...blankCell(), width: 0 };
    } else {
      let col = x;
      for (const ch of text) cells[col++] = { text: ch, width: 1, fg, bg, flags };
    }
  }
  return cells;
}

function decodeGrid(cols: number, rows: CompactRun[][]): DecodedCell[] {
  return rows.flatMap(r => decodeRow(cols, r));
}

test("Ghostty resolves split VT, colours, wide graphemes, cursor-only moves and geometry", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  screen.geometry(200, 50);
  expect(frames).toBeEmpty();
  screen.parse("\x1b[1;3;4;7;38;2;18;");
  screen.parse("52;86m星A\x1b[0m \x1b[48;2;1;2;3m  \x1b[0me\u0301");
  await Bun.sleep(60);
  const grid = frames[0];
  assert(grid?.type === "desk.terminal.grid");
  expect(grid).toMatchObject({ type: "desk.terminal.grid", agent_key: "desk", cols: 200, rows: 50, seq: 1,
    cursor: { visible: true, x: 7, y: 0 } });
  const cells = decodeGrid(grid.cols, grid.runs);
  expect(cells).toHaveLength(10000);
  expect(cells[0]).toMatchObject({ text: "星", width: 2, fg: 0x123456, flags: 275 });
  expect(cells[1]!.width).toBe(0);
  expect(cells[2]!.text).toBe("A");
  expect(cells[4]).toMatchObject({ text: " ", width: 1, bg: 0x010203 });
  expect(cells[5]).toMatchObject({ text: " ", width: 1, bg: 0x010203 });
  expect(cells[6]).toMatchObject({ text: "e\u0301", width: 1 });
  screen.parse("\x1b[3;8HX");
  await Bun.sleep(55);
  const patch = frames[1];
  assert(patch?.type === "desk.terminal.rows");
  expect(patch.cols).toBe(200);
  expect(patch.rows.map(r => r.index)).toEqual([2]);
  expect(decodeRow(200, patch.rows[0]!.runs)[7]!.text).toBe("X");
  expect(Buffer.byteLength(JSON.stringify({ v: 1, ...patch }))).toBeLessThan(350);
  screen.parse("\x1b[H");
  await Bun.sleep(55);
  expect(frames[2]).toMatchObject({ type: "desk.terminal.rows", cursor: { x: 0, y: 0 } });
  screen.geometry(100, 40);
  await Bun.sleep(480);
  expect(frames[3]).toMatchObject({ type: "desk.terminal.grid", cols: 100, rows: 40 });
  screen.clear();
});

test("Kitty pixels precede image-only patches, follow scroll and release the resize hold", async () => {
  const frames: ScreenFrame[] = [];
  const packets: Buffer[] = [];
  const screen = new TerminalScreen("desk", f => frames.push(f), undefined, undefined, packet => {
    packets.push(packet);
    expect(frames.at(-1)).not.toHaveProperty("images");
  });
  const rgba = Buffer.alloc(800, 255);
  const kitty = `\x1b_Ga=T,f=32,s=10,v=20,i=1,c=4,r=2,C=1;${rgba.toString("base64")}\x1b\\`;
  try {
    screen.geometry(80, 6);
    screen.parse("\x1b[H");
    await Bun.sleep(55);
    screen.parse(kitty + "\x1b_Ga=p,i=1,c=3,r=2,X=5,Y=5,z=-1,C=1;\x1b\\");
    await Bun.sleep(55);
    const packet = packets[0]!;
    expect(packets).toHaveLength(1);
    const key = packet.readUInt32LE(4);
    expect([0, 4, 8, 12, 16, 20, 24].map(i => packet.readUInt32LE(i))).toEqual([1, key, 0, 3, 10, 20, 1]);
    expect(inflateSync(packet.subarray(28))).toEqual(rgba);
    const images = [[key, 1, -1, 0.5, 0.25, 2.5, 1.75, 0, 0, 10, 20], [key, 2, 0, 0, 0, 4, 2, 0, 0, 10, 20]];
    expect(frames[1]).toMatchObject({ type: "desk.terminal.rows", rows: [], images });
    screen.geometry(80, 6, true);
    await Bun.sleep(55);
    expect(frames[2]).toMatchObject({ type: "desk.terminal.grid", images });
    screen.parse("\x1b[6;1H\n");
    await Bun.sleep(55);
    const scroll = frames[3];
    assert(scroll?.type === "desk.terminal.rows");
    expect(scroll.images?.map(p => p[4])).toEqual([-0.75, -1]);
    screen.parse("A");
    await Bun.sleep(55);
    expect(frames[4]).not.toHaveProperty("images");
    expect(packets).toHaveLength(1);
    screen.parse("\x1b_Ga=d,d=A;\x1b\\");
    await Bun.sleep(55);
    expect(frames[5]).toMatchObject({ rows: [], images: [] });
    screen.clear();
    screen.geometry(80, 6);
    screen.parse("\x1b[H");
    await Bun.sleep(55);
    screen.geometry(100, 8);
    screen.parse(kitty.slice(0, -2));
    screen.parse(kitty.slice(-2));
    await Bun.sleep(100);
    expect(packets).toHaveLength(2);
    const next = packets[1]!.readUInt32LE(4);
    expect(next).not.toBe(key);
    expect(frames.at(-1)).toMatchObject({ type: "desk.terminal.grid", cols: 100, images: [[next, ...images[1]!.slice(1)]] });
  } finally {
    screen.clear();
  }
});

test("a geometry resize coalesces an immediate SIGWINCH repaint into the first resized grid", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  try {
    screen.geometry(80, 24);
    screen.parse("narrow prompt");
    await Bun.sleep(55);
    expect(frames).toHaveLength(1);
    frames.length = 0;

    // Resize to wide, then receive the TUI's SIGWINCH redraw 10 ms later.
    screen.geometry(160, 48);
    await Bun.sleep(10);
    expect(frames).toBeEmpty();
    screen.parse("\x1b[2J\x1b[H" + "W".repeat(150));
    await Bun.sleep(130);
    expect(frames).toHaveLength(1);
    const grid = frames[0];
    assert(grid?.type === "desk.terminal.grid");
    expect(grid.cols).toBe(160);
    expect(grid.rows).toBe(48);
    const row0 = decodeRow(160, grid.runs[0]!).map(c => c.text || " ").join("").trimEnd();
    expect(row0).toBe("W".repeat(150));
  } finally {
    screen.clear();
  }
});

test("post-resize replay dump is held until the TUI's delayed live SIGWINCH redraw lands", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  try {
    screen.geometry(80, 24);
    screen.parse("narrow prompt", true);
    await Bun.sleep(55);
    expect(frames).toHaveLength(1);
    frames.length = 0;

    // Host sends pane-geometry(160, 48) followed immediately by herdr's stale replay:true dump.
    screen.geometry(160, 48);
    await Bun.sleep(5);
    screen.parse("\x1b[2J\x1b[H" + "N".repeat(75), true);
    // Still waiting for the TUI's live SIGWINCH redraw 160 ms later: must not flush stale replay.
    await Bun.sleep(160);
    expect(frames).toBeEmpty();

    // TUI finishes SIGWINCH layout and emits live (!replay) wide redraw.
    screen.parse("\x1b[2J\x1b[H" + "L".repeat(150), false);
    await Bun.sleep(130);
    expect(frames).toHaveLength(1);
    const grid = frames[0];
    assert(grid?.type === "desk.terminal.grid");
    expect(grid.cols).toBe(160);
    expect(grid.rows).toBe(48);
    const row0 = decodeRow(160, grid.runs[0]!).map(c => c.text || " ").join("").trimEnd();
    expect(row0).toBe("L".repeat(150));
  } finally {
    screen.clear();
  }
});

test.each([
  ["hide cursor", ["\x1b[?25l"]],
  ["sgr0 reset", ["\x1b(B\x1b[m"]],
  ["split hide cursor", ["\x1b[", "?25l"]],
  ["clear and home", ["\x1b[2J\x1b[H"]],
  ["erase line at col 76", ["\x1b[1;76H\x1b[K"]],
  ["erase line at col 11", ["\x1b[1;11H\x1b[K"]],
  ["bg clear and home", ["\x1b[48;2;16;16;16m\x1b[2J\x1b[H"]],
  ["bottom newline", ["\x1b[48;1H\n"]],
  ["delete line at home", ["\x1b[1;1H\x1b[M"]],
  ["osc title", ["\x1b]0;Window Title\x07"]],
  ["kitty delete", ["\x1b_Ga=d\x1b\\"]],
  ["blank row fill", ["\x1b[1;1H" + " ".repeat(75)]],
] as const)("early control bytes after geometry resize do not shorten the wait before the SIGWINCH repaint (%s)", async (_, chunks) => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  try {
    screen.geometry(80, 24);
    screen.parse("narrow prompt");
    await Bun.sleep(55);
    expect(frames).toHaveLength(1);
    frames.length = 0;

    screen.geometry(160, 48);
    await Bun.sleep(5);
    screen.parse("\x1b[2J\x1b[H" + "S".repeat(75) + "\r\n" + "T".repeat(75), true);
    for (const chunk of chunks) {
      screen.parse(chunk);
      await Bun.sleep(5);
    }
    await Bun.sleep(100);
    expect(frames).toBeEmpty();
    screen.parse("\x1b[2J\x1b[H" + "R".repeat(150) + "\x1b[?25h");
    await Bun.sleep(130);
    expect(frames).toHaveLength(1);
    const grid = frames[0];
    assert(grid?.type === "desk.terminal.grid");
    expect(grid.cols).toBe(160);
    expect(grid.rows).toBe(48);
    const row0 = decodeRow(160, grid.runs[0]!).map(c => c.text || " ").join("").trimEnd();
    expect(row0).toBe("R".repeat(150));
  } finally {
    screen.clear();
  }
});

test.each([
  ["plain delete-line", "\x1b[2J\x1b[Hstatus\r\nold first\r\nold second", ["\x1b[1;1Hstatus\x1b[2;1H\x1b[M"]],
  ["sync delete-line", "\x1b[2J\x1b[Hstatus\r\nold first\r\nold second", ["\x1b[?2026h\x1b[1;1Hstatus\x1b[2;1H\x1b[M\x1b[?2026l"]],
  ["delete-line with CSI b", "\x1b[2J\x1b[H###\r\nold first\r\nold second", ["\x1b[2;1H\x1b[M\x1b[1;1H#\x1b[2b"]],
  ["alt trailing space", "\x1b[?1049h\x1b[2J\x1b[48;157Hdone", ["\x1b[48;157Hdone "]],
  ["alt trailing sgr", "\x1b[?1049h\x1b[2J\x1b[48;157Hdone", ["\x1b[48;157Hdone \x1b[0m"]],
  ["alt trailing sgr0", "\x1b[?1049h\x1b[2J\x1b[48;157Hdone", ["\x1b[48;157Hdone\x1b(B\x1b[m "]],
  ["alt repeat blank", "\x1b[?1049h\x1b[2J\x1b[1;1Hstale", ["\x1b[48;150H \x1b[15b"]],
  ["alt split repeat blank", "\x1b[?1049h\x1b[2J\x1b[1;1Hstale", ["\x1b[48;150H ", "\x1b[15b"]],
] as const)("unchanged glyph rewrite combined with delete-line in one frame does not release the resize hold (%s)", async (_, replay, chunks) => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  try {
    screen.geometry(80, 24);
    screen.parse("narrow prompt");
    await Bun.sleep(55);
    expect(frames).toHaveLength(1);
    frames.length = 0;

    screen.geometry(160, 48);
    await Bun.sleep(5);
    screen.parse(replay, true);
    await Bun.sleep(5);
    for (const chunk of chunks) {
      screen.parse(chunk);
      await Bun.sleep(5);
    }
    await Bun.sleep(110);
    expect(frames).toBeEmpty();

    screen.parse("\x1b[2J\x1b[H" + "W".repeat(150));
    await Bun.sleep(130);
    expect(frames).toHaveLength(1);
    const grid = frames[0];
    assert(grid?.type === "desk.terminal.grid");
    expect(grid.cols).toBe(160);
    expect(grid.rows).toBe(48);
    const row0 = decodeRow(160, grid.runs[0]!).map(c => c.text || " ").join("").trimEnd();
    expect(row0).toBe("W".repeat(150));
  } finally {
    screen.clear();
  }
});

test.each([
  ["plain", ["\x1b[2;1H#\x1b[139b"]],
  ["sync", ["\x1b[?2026h\x1b[2;1H#\x1b[139b\x1b[?2026l"]],
  ["split", ["\x1b[2;1H#\x1b[13", "9b"]],
] as const)("CSI b repeat border after unchanged prefix releases the resize hold without waiting for fallback (%s)", async (_, chunks) => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  try {
    screen.geometry(80, 24);
    screen.parse("narrow prompt");
    await Bun.sleep(55);
    expect(frames).toHaveLength(1);
    frames.length = 0;

    screen.geometry(160, 48);
    await Bun.sleep(5);
    screen.parse("\x1b[2J\x1b[2;1H#", true);
    await Bun.sleep(5);
    for (const chunk of chunks) screen.parse(chunk);
    // Should settle well before the 450 ms no-redraw fallback.
    await Bun.sleep(130);
    expect(frames).toHaveLength(1);
    const grid = frames[0];
    assert(grid?.type === "desk.terminal.grid");
    expect(grid.cols).toBe(160);
    expect(grid.rows).toBe(48);
    const row1 = decodeRow(160, grid.runs[1]!).map(c => c.text || " ").join("").trimEnd();
    expect(row1).toBe("#".repeat(140));
  } finally {
    screen.clear();
  }
});

test.serial("large styled post-resize redraws with CSI m and xterm sgr0 resets stay fast", async () => {
  for (const reset of ["\x1b[m", "\x1b(B\x1b[m"]) {
    const frames: ScreenFrame[] = [];
    const screen = new TerminalScreen("desk", m => frames.push(m));
    try {
      screen.geometry(80, 24);
      screen.parse("init");
      await Bun.sleep(50);
      frames.length = 0;

      screen.geometry(320, 90);
      const line = Array.from({ length: 40 }, (_, i) => `\x1b[38;2;${(i * 6) % 256};180;220mt${i}${reset}`).join(" ");
      const body = Array.from({ length: 89 }, () => line).join("\r\n");
      screen.parse("\x1b[?1049h\x1b[2J\x1b[H" + body + "\r\n" + line, true);
      const t0 = performance.now();
      screen.parse("\x1b[H" + body + "\r\n" + line.slice(0, -10) + "CHANGED", false);
      const dt = performance.now() - t0;
      expect(dt).toBeLessThan(50);
      await Bun.sleep(130);
      expect(frames).toHaveLength(1);
      const grid = frames[0];
      assert(grid?.type === "desk.terminal.grid");
      expect(grid.cols).toBe(320);
      expect(grid.rows).toBe(90);
    } finally {
      screen.clear();
    }
  }
});

test("split synchronized-output live redraw after replay dump flushes cleanly once sync closes", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  try {
    screen.geometry(80, 24);
    screen.parse("narrow prompt", true);
    await Bun.sleep(55);
    expect(frames).toHaveLength(1);
    frames.length = 0;

    screen.geometry(160, 48);
    await Bun.sleep(5);
    screen.parse("\x1b[2J\x1b[H" + "S".repeat(75), true);
    await Bun.sleep(30);
    // Start synchronized redraw in chunk 1 without closing it yet.
    screen.parse("\x1b[?2026h\x1b[2J\x1b[H" + "Z".repeat(150));
    await Bun.sleep(75);
    expect(frames).toBeEmpty();
    // Finish synchronized redraw with a control-only close chunk.
    screen.parse("\x1b[?2026l");
    await Bun.sleep(130);
    expect(frames).toHaveLength(1);
    const grid = frames[0];
    assert(grid?.type === "desk.terminal.grid");
    expect(grid.cols).toBe(160);
    expect(grid.rows).toBe(48);
    const row0 = decodeRow(160, grid.runs[0]!).map(c => c.text || " ").join("").trimEnd();
    expect(row0).toBe("Z".repeat(150));
  } finally {
    screen.clear();
  }
});

test("synchronized and streaming post-resize redraws settle cleanly while replay-only blocks keep holding", async () => {
  const resized = async (body: (screen: TerminalScreen, frames: ScreenFrame[]) => Promise<void>) => {
    const frames: ScreenFrame[] = [];
    const screen = new TerminalScreen("desk", m => frames.push(m));
    try {
      screen.geometry(80, 24);
      screen.parse("narrow prompt");
      await Bun.sleep(55);
      frames.length = 0;
      screen.geometry(160, 48);
      await Bun.sleep(5);
      screen.parse("\x1b[2J\x1b[H" + "S".repeat(75), true);
      await Bun.sleep(5);
      await body(screen, frames);
    } finally {
      screen.clear();
    }
  };
  const row0 = (frames: ScreenFrame[]) => {
    const grid = frames[0];
    assert(grid?.type === "desk.terminal.grid");
    expect([grid.cols, grid.rows]).toEqual([160, 48]);
    return decodeRow(160, grid.runs[0]!).map(c => c.text || " ").join("").trimEnd();
  };

  for (const chunks of [
    ["\x1b[?2026h\x1b[2J\x1b[H" + "Z".repeat(150) + "\x1b[?2026l"],
    ["\x1b[?2026h\x1b[2J\x1b[H" + "Z".repeat(150), "\x1b[?2026l"],
  ]) {
    await resized(async (screen, frames) => {
      for (const chunk of chunks.slice(0, -1)) {
        screen.parse(chunk);
        await Bun.sleep(20);
        expect(frames).toBeEmpty();
      }
      screen.parse(chunks.at(-1)!);
      await Bun.sleep(25);
      expect(frames).toBeEmpty();
      await Bun.sleep(110);
      expect(frames).toHaveLength(1);
      expect(row0(frames)).toBe("Z".repeat(150));
    });
  }

  // A synchronized block that only erases or rewrites unchanged text keeps holding.
  await resized(async (screen, frames) => {
    screen.parse("\x1b[?2026h\x1b[1;1H" + "S".repeat(75) + "\x1b[2;1H\x1b[K\x1b[?2026l");
    await Bun.sleep(110);
    expect(frames).toBeEmpty();
  });

  // Streaming live redraws without synchronized output still wait for the settle window.
  await resized(async (screen, frames) => {
    screen.parse("\x1b[2J\x1b[H" + "L".repeat(150));
    await Bun.sleep(25);
    expect(frames).toBeEmpty();
    await Bun.sleep(110);
    expect(frames).toHaveLength(1);
    expect(row0(frames)).toBe("L".repeat(150));
  });
});

test("a geometry frame can change fixed sizing without changing dimensions", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  try {
    screen.geometry(80, 24);
    screen.parse("prompt> ");
    await Bun.sleep(55);
    screen.geometry(80, 24, true);
    await Bun.sleep(55);
    expect(frames).toHaveLength(2);
    expect(frames.at(-1)).toMatchObject({ type: "desk.terminal.grid", cols: 80, rows: 24, fixed: true });
    screen.geometry(80, 24);
    await Bun.sleep(55);
    expect(frames).toHaveLength(3);
    expect(frames.at(-1)).toMatchObject({ type: "desk.terminal.grid", cols: 80, rows: 24 });
    expect(frames.at(-1)).not.toHaveProperty("fixed");
  } finally {
    screen.clear();
  }
});

test("wheel uses local history and Ghostty encodes the active agent's keyboard modes", async () => {
  const cells: DecodedCell[] = [];
  const screen = new TerminalScreen("desk", m => {
    if (m.type === "desk.terminal.grid") cells.splice(0, cells.length, ...decodeGrid(m.cols, m.runs));
    if (m.type === "desk.terminal.rows") for (const row of m.rows) cells.splice(row.index * 8, 8, ...decodeRow(8, row.runs));
  });
  screen.geometry(8, 2);
  screen.parse("a\r\nb\r\nc\r\nd\r\ne");
  for (const [lines, top] of [[99, "a"], [-1, "b"], [0, "d"]] as const) {
    screen.scroll(lines);
    await Bun.sleep(55);
    expect(cells[0]?.text).toBe(top);
  }
  const key = (key: string, text = "", shift = false, ctrl = false, alt = false) =>
    screen.encode({ key, text, shift, ctrl, alt });
  expect(key("", "星🌠")).toBe("星🌠");
  expect(key("Enter")).toBe("\r");
  expect(key("Enter", "", true)).toBe("\x1b\r");
  expect(key("Up")).toBe("\x1b[A");
  screen.parse("\x1b[?1h");
  expect(key("Up")).toBe("\x1bOA");
  expect(key("Tab", "", true)).toBe("\x1b[Z");
  expect(key("C", "", false, true)).toBe("\x03");
  expect(key("b", "", false, false, true)).toBe("\x1bb");
  expect(key("Backspace", "", false, true)).toBe("\x17");
  for (const bad of ["Enter\r", "\x1b[A", "\t", "\ud800", "\u2028"]) expect(key("", bad)).toBeUndefined();
  for (const bad of ["constructor", "F1", "x", "", "\r"]) expect(key(bad)).toBeUndefined();
  expect(key("Enter", "a")).toBeUndefined();
  screen.clear();
  expect(key("Enter")).toBeUndefined();
});

test("screen headers report mouse/alternate modes and encodeWheel matches active TUI mode", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  screen.geometry(80, 24);
  screen.parse("prompt> ");
  await Bun.sleep(55);
  expect(frames[0]).toMatchObject({ type: "desk.terminal.grid", mouse: false, alternate: false });
  expect(screen.encodeWheel({ delta: 1, col: 10, row: 5, shift: false, ctrl: false, alt: false })).toBeUndefined();

  // Enable SGR mouse mode without alternate screen.
  screen.parse("\x1b[?1000h\x1b[?1006h");
  await Bun.sleep(55);
  expect(frames.at(-1)).toMatchObject({ type: "desk.terminal.rows", mouse: true, alternate: false });
  expect(screen.encodeWheel({ delta: 1, col: 10, row: 5, shift: false, ctrl: false, alt: false })).toBe("\x1b[<64;11;6M");
  expect(screen.encodeWheel({ delta: -1, col: 10, row: 5, shift: false, ctrl: false, alt: false })).toBe("\x1b[<65;11;6M");
  expect(screen.encodeWheel({ delta: 2, col: 0, row: 0, shift: false, ctrl: false, alt: false })).toBe("\x1b[<64;1;1M".repeat(2));
  expect(screen.encodeWheel({ delta: 10, col: 0, row: 0, shift: false, ctrl: false, alt: false })).toBe("\x1b[<64;1;1M".repeat(5));
  expect(screen.encodeWheel({ delta: 0, col: 0, row: 0, shift: false, ctrl: false, alt: false })).toBeUndefined();

  // Disable mouse mode and enter alternate screen (alternate-scroll via arrow keys).
  screen.parse("\x1b[?1000l\x1b[?1006l\x1b[?1049h");
  await Bun.sleep(55);
  expect(frames.at(-1)).toMatchObject({ type: "desk.terminal.rows", mouse: false, alternate: true });
  expect(screen.encodeWheel({ delta: 3, col: 10, row: 5, shift: false, ctrl: false, alt: false })).toBe("\x1b[A".repeat(3));
  expect(screen.encodeWheel({ delta: -2, col: 10, row: 5, shift: false, ctrl: false, alt: false })).toBe("\x1b[B".repeat(2));

  // Leave alternate screen back to normal screen.
  screen.parse("\x1b[?1049l");
  await Bun.sleep(55);
  expect(frames.at(-1)).toMatchObject({ type: "desk.terminal.rows", mouse: false, alternate: false });
  expect(screen.encodeWheel({ delta: 1, col: 10, row: 5, shift: false, ctrl: false, alt: false })).toBeUndefined();
  screen.clear();
  expect(screen.encodeWheel({ delta: 1, col: 10, row: 5, shift: false, ctrl: false, alt: false })).toBeUndefined();
});

test.serial("large alternate grid recovers even when the synchronized first paint never ends", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", frame => frames.push(frame));
  screen.geometry(200, 120);
  screen.parse("history\r\n".repeat(10_000) + "\x1b[?2026h\x1b[?1049h\x1b[38;2;244;114;58;48;2;16;16;16m" + "X".repeat(24_000));
  await Bun.sleep(1150);
  const grid = frames.at(-1);
  assert(grid?.type === "desk.terminal.grid");
  const cells = decodeGrid(grid.cols, grid.runs);
  expect(cells).toHaveLength(24000);
  expect(cells.at(-1)).toMatchObject({ text: "X", fg: 0xf4723a, bg: 0x101010 });
  expect(Buffer.byteLength(JSON.stringify({ v: 1, ...grid }))).toBeLessThan(64 * 1024);
  screen.geometry(268, 76);
  screen.parse("\x1b[?1049l\x1b[Hnew");
  await Bun.sleep(130);
  expect(frames.at(-1)).toMatchObject({ type: "desk.terminal.grid", cols: 268, rows: 76 });
  screen.clear();
});

test.serial("small interactive updates flush at up to 60 Hz", async () => {
  let count = 0;
  const screen = new TerminalScreen("desk", m => {
    if (m.type === "desk.terminal.rows") count++;
  });
  screen.geometry(80, 24);
  screen.parse("init");
  await Bun.sleep(50);
  const start = performance.now();
  for (let i = 0; i < 20; i++) {
    screen.parse(String.fromCharCode(97 + (i % 26)));
    await Bun.sleep(Math.max(0, start + (i + 1) * 18 - performance.now()));
  }
  await Bun.sleep(30);
  // At 30 Hz (33.3 ms), 360 ms yields at most 11 frames; at 60 Hz (16.7 ms), >= 15.
  expect(count).toBeGreaterThanOrEqual(15);
  screen.clear();
});

test.serial("a 2 MB/s burst skips blocked pictures but never drops bytes or exceeds 30 Hz", async () => {
  const times: number[] = [];
  let blocked = true;
  let cells: DecodedCell[] = [];
  const screen = new TerminalScreen("desk", m => {
    if (m.type === "desk.terminal.status") return;
    times.push(performance.now());
    if (m.type === "desk.terminal.grid") cells = decodeGrid(m.cols, m.runs);
    else for (const row of m.rows) cells.splice(row.index * 120, 120, ...decodeRow(120, row.runs));
  }, () => blocked);
  screen.geometry(120, 36);
  const line = "\r" + "#".repeat(99);
  const chunk = line.repeat(200);
  const start = performance.now();
  const cpu = process.cpuUsage();
  for (let i = 0; i < 100; i++) {
    if (i === 10) { expect(times).toBeEmpty(); blocked = false; }
    screen.parse(chunk + `\x1b[2;1H${i}\x1b[H`);
    await Bun.sleep(Math.max(0, start + (i + 1) * 10 - performance.now()));
  }
  await Bun.sleep(60);
  const { user, system } = process.cpuUsage(cpu);
  console.log(`2 MB burst: ${(user + system) / 10000}% core, ${times.length} pictures`);
  expect(times.length).toBeLessThanOrEqual(30);
  expect(times.length).toBeGreaterThan(1);
  expect(cells.slice(120, 122).map(c => c.text).join("")).toBe("99");
  expect(cells.slice(0, 99).map(c => c.text).join("")).toBe("#".repeat(99));
  screen.parse("sensitive");
  screen.clear();
  const count = times.length;
  await Bun.sleep(55);
  expect(times.length).toBe(count);
});

test("extracts OSC 8 and plain-text URLs with punctuation trimming, precedence, and scheme filtering", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  screen.geometry(80, 6);
  // Row 0: plain-text URLs with trailing punctuation and balanced parens
  screen.parse("See (https://en.wikipedia.org/wiki/Rust_(lang)), http://localhost:3000/a.\r\n");
  // Row 1: OSC 8 hyperlink with custom label + OSC 8 taking precedence over plain-text URL
  screen.parse("\x1b]8;;https://docs.example/guide\x1b\\Guide\x1b]8;;\x1b\\ \x1b]8;;https://real.example\x1b\\https://shown.example\x1b]8;;\x1b\\\r\n");
  // Row 2: a file link between unsafe OSC 8 schemes and an overly long URL, all rejected (even if visible text looks like a URL)
  const tooLong = `https://example.com/${"x".repeat(2040)}`;
  screen.parse(
    "\x1b]8;;javascript:alert(1)\x1b\\https://fake\x1b]8;;\x1b\\.example " +
    "\x1b]8;;file:///etc/passwd\x1b\\file\x1b]8;;\x1b\\ " +
    "\x1b]8;;data:text/html,hi\x1b\\data\x1b]8;;\x1b\\ " +
    `\x1b]8;;${tooLong}\x1b\\long\x1b]8;;\x1b\\\r\n`,
  );
  // Row 3: plain text without links
  screen.parse("plain text only");
  await Bun.sleep(60);

  const grid = frames[0];
  assert(grid?.type === "desk.terminal.grid");
  expect(grid.links).toBeDefined();
  expect(grid.links![0]).toEqual([
    [5, 46, "https://en.wikipedia.org/wiki/Rust_(lang)"],
    [49, 72, "http://localhost:3000/a"],
  ]);
  expect(grid.links![1]).toEqual([
    [0, 5, "https://docs.example/guide"],
    [6, 27, "https://real.example"],
  ]);
  // A file link carries its type. Nothing else than http, https and files is a link.
  expect(grid.links![2]).toEqual([[21, 25, "/etc/passwd", "file"]]);
  expect(grid.links![3]).toEqual([]);

  // Clear links on a grid without any links -> grid.links omitted for compactness.
  screen.geometry(40, 4);
  screen.parse("\x1b[2J\x1b[Hno links here");
  await Bun.sleep(130);
  const compact = frames.at(-1);
  assert(compact?.type === "desk.terminal.grid");
  expect(compact.links).toBeUndefined();
  screen.clear();
});

async function linksOf(text: string, cols = 100, rows = 4) {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  screen.geometry(cols, rows);
  screen.parse(text);
  await Bun.sleep(60);
  screen.clear();
  const grid = frames[0];
  assert(grid?.type === "desk.terminal.grid");
  return grid.links ?? [];
}

test("absolute, home and file URI paths of any type are links, up to their punctuation", async () => {
  for (const [text, start, end, path] of [
    ["/a/b.png", 0, 8, "/a/b.png"],
    ["saved (/tmp/out/shot.webp).", 7, 25, "/tmp/out/shot.webp"],
    ["see '~/work/notes.md', then", 5, 20, "~/work/notes.md"],
    ["file:///home/fern/a%20b.png", 0, 27, "/home/fern/a b.png"],
    ["file:///C:/Users/fern/a.png", 0, 27, "C:/Users/fern/a.png"],
    ["/tmp/사진.png ok", 0, 13, "/tmp/사진.png"],
    ["/opt/x/archive.tar.gz", 0, 21, "/opt/x/archive.tar.gz"],
  ] as const) {
    expect((await linksOf(text))[0], text).toEqual([[start, end, path, "file"]]);
  }
  expect((await linksOf("out=/srv/app/main.ts:12:5"))[0]).toEqual([[4, 25, "/srv/app/main.ts", "file", 12]]);
  expect((await linksOf("/a/b.png,/c/d.log:/e/f.jar"))[0]).toEqual([
    [0, 8, "/a/b.png", "file"], [9, 17, "/c/d.log", "file"], [18, 26, "/e/f.jar", "file"],
  ]);
});

test("a quoted path is taken whole, spaces included, or not at all", async () => {
  for (const [text, start, end, path] of [
    ["`/tmp/Screenshot 2026-12-24.png`", 1, 31, "/tmp/Screenshot 2026-12-24.png"],
    ["`/tmp/build.v1 final.png`", 1, 24, "/tmp/build.v1 final.png"],
    ["saved '~/My Shots/a.v1, b.png'.", 7, 29, "~/My Shots/a.v1, b.png"],
    ['"C:\\Program Files\\a.v1 b.png"', 1, 28, "C:\\Program Files\\a.v1 b.png"],
    ["'/tmp/a.png', it's done", 1, 11, "/tmp/a.png"],
  ] as const) {
    expect((await linksOf(text))[0], text).toEqual([[start, end, path, "file"]]);
  }
  expect((await linksOf('open "/srv/my app/main.ts:12:5" now'))[0]).toEqual([[6, 30, "/srv/my app/main.ts", "file", 12]]);
  // Linking the part before the space would open another file.
  expect(await linksOf("`/tmp/build.v1 final`\r\n'/tmp/*.v1 b.png'")).toEqual([]);
  // A quoted command or list names several files.
  expect((await linksOf("`/bin/cp /tmp/a.png ~/b.png` \"/c.png,/d.png\""))[0]).toEqual([
    [9, 19, "/tmp/a.png", "file"], [20, 27, "~/b.png", "file"], [30, 36, "/c.png", "file"], [37, 43, "/d.png", "file"],
  ]);
});

test("Windows paths keep their drive with either separator", async () => {
  for (const [text, start, end, path] of [
    ["D:\\Work\\shots\\mockup.png", 0, 24, "D:\\Work\\shots\\mockup.png"],
    ["D:/Work/shots/mockup.png", 0, 24, "D:/Work/shots/mockup.png"],
    ["error:/a/b.png", 6, 14, "/a/b.png"],
  ] as const) {
    expect((await linksOf(text))[0], text).toEqual([[start, end, path, "file"]]);
  }
  expect((await linksOf("saved (c:\\a\\b.ts:12)."))[0]).toEqual([[7, 19, "c:\\a\\b.ts", "file", 12]]);
  expect(await linksOf("D:\\\r\nD:mockup.png\r\nD:\\Work\\.config\r\ns://bucket/a.png")).toEqual([]);
});

test("a line cut by the top or bottom of the screen keeps its links", async () => {
  const url = "https://a.example/assets/dusk.png", path = "/srv/build.v1/x/dusk.png";
  // 17 columns. The first row of each is above the screen, so only its rest shows.
  expect(await linksOf(`${url}\r\nx\r\ny\r\nz`, 17)).toEqual([[[0, 16, url]], [], [], []]);
  expect(await linksOf(`${path}\r\nx\r\ny\r\nz`, 17)).toEqual([[[0, 7, path, "file"]], [], [], []]);
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  screen.geometry(13, 3);
  screen.parse(`a\r\nb\r\n${path}\r\nx\r\ny\r\nz`);
  await Bun.sleep(60);
  screen.scroll(99);
  await Bun.sleep(60);
  const scrolled = frames.at(-1);
  assert(scrolled?.type === "desk.terminal.rows");
  expect(scrolled.rows.find(row => row.index === 2)?.links).toEqual([[0, 13, path, "file"]]);
  screen.clear();

  // The rest changes below the edge, while no visible row does.
  screen.geometry(13, 3);
  screen.parse(`a\r\nb\r\n${path}`);
  await Bun.sleep(60);
  screen.scroll(1);
  await Bun.sleep(60);
  screen.parse("\x1b[3;1H/y/dawn.png");
  await Bun.sleep(60);
  const rewritten = frames.at(-1);
  screen.clear();
  assert(rewritten?.type === "desk.terminal.rows");
  expect(rewritten.rows.map(row => [row.index, row.links])).toEqual([[2, [[0, 13, "/srv/build.v1/y/dawn.png", "file"]]]]);
});

test("slash commands, dates, fractions, parent paths and web addresses are not file links", async () => {
  const texts = ["/", "~/", "/model", "/usr/bin/env", "12/24/2026", "1/2.5", "9/10", "../a/b.png", "…/a/b.png", "@/ui/menu.ts", "$(pwd)/a.png", "/tmp/*.png", "/usr/lib/python3.12", "/home/fern/.config",
    "//cdn.example/a.png", "ftp://a.example/b.png", "localhost:3000/a.png", "file://nas/a.png", "file:///", "/a/b.png?x=1"];
  expect(await linksOf(texts.join("\r\n"), 100, texts.length)).toEqual([]);
  for (const url of ["https://a.example/b/c.png", "http://a.example:80/x,/b/c.png", `https://a.example/${"x".repeat(2040)}/c.png`]) {
    expect((await linksOf(url, 100, 30)).flat().filter(link => link[3] === "file"), url).toEqual([]);
  }
  expect((await linksOf("https://a.example/b/c.png /d/e.png"))[0]).toEqual([
    [0, 25, "https://a.example/b/c.png"], [26, 34, "/d/e.png", "file"],
  ]);
});

// Each text, then its links: the underlined words, and the path and line when they differ.
const SHORT_PATHS: [text: string, ...links: [shown: string, path?: string, line?: number][]][] = [
  ["docs/photo.png", ["docs/photo.png"]],
  ["./a.ts", ["./a.ts"]],
  ["game/core/x.gd", ["game/core/x.gd"]],
  ["see (src/ui/menu.gd).", ["src/ui/menu.gd"]],
  ["[id]/page.tsx and [docs/a.md]", ["[id]/page.tsx"], ["docs/a.md"]],
  ["[the menu](src/menu.ts)", ["src/menu.ts"]],
  ["and/or.txt .github/ci.yml", ["and/or.txt"], [".github/ci.yml"]],
  ["main.ts, photo.PNG and README.md.", ["main.ts"], ["photo.PNG"], ["README.md"]],
  ["• Read(screen.ts)", ["screen.ts"]],
  ["a.gd b.sh c.rs d.jpg e.py f.json g.yml h.yaml", ["a.gd"], ["b.sh"], ["c.rs"], ["d.jpg"], ["e.py"], ["f.json"], ["g.yml"], ["h.yaml"]],
  ["--config=vite.config.ts", ["vite.config.ts"]],
  ["a.ts:12", ["a.ts:12", "a.ts", 12]],
  ["at a.ts:12:4: oops", ["a.ts:12:4", "a.ts", 12]],
  ["src/a.ts#L12 b.rs#L3-L9 c.md:4-8", ["src/a.ts#L12", "src/a.ts", 12], ["b.rs#L3-L9", "b.rs", 3], ["c.md:4-8", "c.md", 4]],
  ["a.ts:0", ["a.ts:0", "a.ts"]],
  ["/srv/a.ts#L7", ["/srv/a.ts#L7", "/srv/a.ts", 7]],
  ["Node.js Next.js Vue.js Three.js"],
  ["console.log(1) process.env example.com e.g. foo.bar user.name"],
  ["v1.2.3 2.0.0-rc.1 1.5"],
  ["call data.json() and res.json()"],
  ["github.com/a/b.html www.site.org/a.png 127.0.0.1/a.png"],
  ["../a.ts src/../b.ts /srv/../c.ts a/.../d.ts"],
  ["$(pwd)/a.png ${dir}/b.png /tmp/*.png @/ui/menu.ts"],
  ["host:srv/a.png localhost:3000/a.png src\\a.ts"],
  ["src/ui .env Makefile feature/login"],
  ["see `docs/Summer campaign.png` now", ["docs/Summer campaign.png"]],
  ['open "Summer campaign.png" or \'My Docs/a.png\'', ["Summer campaign.png"], ["My Docs/a.png"]],
  ["`src/My App/main.ts:12`", ["src/My App/main.ts:12", "src/My App/main.ts", 12]],
  ["`../shots/Summer campaign.png`"],
  // Quoted text with spaces may be one name, so no part of it is guessed. A whole path starts itself.
  ["`my photos/shot.png` `../screenshots.v2 final.png`"],
  ["`old.d my/shot.png` `my photos/shot.png:3`"],
  ["`cat src/a.ts` 'tools/run.sh b.png'"],
  ["`Run.sh --in a.png` `diff /tmp/a.ts b.ts`", ["/tmp/a.ts"]],
  ["`a.ts` then `b c/d.ts` and e.ts", ["a.ts"], ["e.ts"]],
  ["it's in docs/a.md, isn't it's b.md", ["docs/a.md"], ["b.md"]],
  ["GitHub.com/a/b.html gov.uk/a/b.html BBC.co.uk/a.html"],
  ["next.js/packages/a.ts", ["next.js/packages/a.ts"]],
  // A piece glued to more of a name is no path of its own.
  ["Bob's/x.png O'Brien.png app/feed/(..)photo/page.tsx"],
  ["My\\ Docs/a.png docs/my.v2(old)/x.png"],
  ["/srv/my.v2(old)/x.png", ["/srv/my.v2(old)/x.png"]],
  ["Read(docs/a.md) src/b.ts(12,5) x='c.ts'", ["docs/a.md"], ["src/b.ts"], ["c.ts"]],
  ["app/(auth)/page.tsx (app)/layout.tsx", ["app/(auth)/page.tsx"], ["(app)/layout.tsx"]],
  ["see (docs/a.md) and f(x)/y", ["docs/a.md"]],
];

test("short paths that name a file are links, and things that only look like one are not", async () => {
  const links = await linksOf(SHORT_PATHS.map(([text]) => text).join("\r\n"), 100, SHORT_PATHS.length);
  for (const [row, [text, ...expected]] of SHORT_PATHS.entries()) {
    expect(links[row], text).toEqual(expected.map(([shown, path = shown, line]) => {
      const start = text.indexOf(shown);
      return [start, start + shown.length, path, "file", ...(line ? [line] : [])] as never;
    }));
  }
});

test("a line that changes under the same path is sent again", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  screen.geometry(30, 3);
  screen.parse("a.ts:1");
  await Bun.sleep(60);
  screen.parse("\x1b[1;6H2");
  await Bun.sleep(60);
  const patched = frames.at(-1);
  screen.clear();
  assert(patched?.type === "desk.terminal.rows");
  expect(patched.rows.find(row => row.index === 0)?.links).toEqual([[0, 6, "a.ts", "file", 2]]);
});

test("a path an agent wrapped itself links neither piece as a file", async () => {
  // Claude Code and Codex break long lines with real line breaks and a hanging indent.
  for (const [above, below] of [
    ["• Saved it to /home/fern/garden", "  /shots/a.png"],
    ["  see /home/fern/garden/renders/", "  dusk/a.png now"],
    ["  see /srv/garden/renders/2026-1", "  2-24/a.png"],
    ["  │ cat /home/fern/work/game/cor", "  │ e/x.gd"],
    ["• https://a.example/garden/shots", "  /shots/a.png"],
  ] as const) {
    const links = await linksOf(`${above}\r\n${below}`, 34);
    expect(links.flat().filter(link => link[3] === "file"), `${above}|${below}`).toEqual([]);
  }
  // A row that stops short, ends its sentence or is followed by plain words wraps no path.
  for (const [above, below, count] of [
    ["see /home/fern", "  /shots/a.png", 1],
    ["  Saved under /home/fern/shots:", "  /tmp/a.png", 1],
    ["  and it is at /home/fern/a.png", "  as you asked.", 1],
    ["  the files are in this folder:", "  /tmp/a.png", 1],
  ] as const) {
    const links = await linksOf(`${above}\r\n${below}`, 34);
    expect(links.flat(), `${above}|${below}`).toHaveLength(count);
  }
});

test("a wrap links neither piece, however whole the upper one looks", async () => {
  const root = "/home/ricardo/projects/acme-platform";
  // The upper piece reaches the right edge.
  const edge = (upper: string) => "see ".padStart(80 - upper.length) + upper;
  for (const rows of [
    [edge(`${root}/deploy/nginx/etc/nginx/conf.d`), "  /default.conf"],
    [edge("/home/ricardo/projects/acme/test/fixtures/linux/rootfs"), "  /home/deploy/.config/app/settings.conf"],
    [edge(`${root}/web/app/[id]`), "  /page.tsx"],
    [edge(`${root}/web/app/(auth)`), "  /page.tsx"],
    [edge(`${root}/web/(app)/x/(auth)`), "  /page.tsx"],
    // A backup holds a copy of the folders above it, so the rest of its path starts like the whole.
    [edge("/home/ricardo/backups/2026-12-24/laptop-before-reinstall"), "  /home/ricardo/notes.md"],
    [edge(`${root}/web/src/app.`), "  config.ts"],
    // A middle row is one unbroken piece of the same path.
    [edge(`${root}/web/aaaaaaaaaaaa`), `  ${"b".repeat(78)}`, "  /page.tsx"],
  ]) {
    expect((await linksOf(rows.join("\r\n"), 80, 4)).flat(), rows.join("|")).toEqual([]);
  }
});

test("separate lines that each hold a whole path stay links", async () => {
  const root = "/home/ricardo/projects/ovis-world/game/core/terminal";
  const view = `${root}/terminal_view.gd`, full = `${root}/fullscreen.gd`;
  for (const [above, below, count] of [
    [`${view}:702`, `${full}:217`, 2],
    [`  ${view}:702`, `  ${full}:217`, 2],
    [`  ${view}`, `  ${full}`, 2],
    [`${view}`, `${full}`, 2],
    // Any type is a whole path, and so is one that starts from the same root.
    [`  ${root}/public-release.pdf`, `  ${root}/previous-release.pdf`, 2],
    [`⏺ ${root}/public-release.pdf`, `  ${root}/previous-release.pdf`, 2],
    [`  ${root}/public-release-archive`, `  ${root}/previous-release.pdf`, 1],
    // Without an indent the second line is no continuation.
    [`see /home/ricardo/projects/ovis-world/game/core/terminal/and/more/of/them`, "/tmp/a.png", 1],
  ] as const) {
    const links = await linksOf(`${above}\r\n${below}`, 80);
    expect(links.flat(), `${above}|${below}`).toHaveLength(count);
  }
});

test("a row that starts over from the same place is a path of its own", async () => {
  const root = "/home/ricardo/projects/ovis-world/game";
  // Each upper path reaches the right edge.
  for (const [above, below, cols] of [
    [`${root}/core/terminal/terminal_view.gd`, `${root}/core/files/file_viewer.gd`, 76],
    ["game/core/terminal/renderers/terminal_view.gd", "game/core/files/file_viewer.gd:12", 52],
    ["~/projects/ovis-world/docs/screens/terminal.png", "~/Downloads/shot.png", 54],
    ["C:\\Users\\ricardo\\projects\\ovis\\screen.png", "C:\\Users\\ricardo\\shot.png", 48],
    ["(/home/ricardo/projects/ovis-world/a.png)", "/tmp/shot.png", 46],
  ] as const) {
    const links = await linksOf(`  ${above}\r\n  ${below}`, cols);
    expect(links.flat(), `${above}|${below}`).toHaveLength(2);
  }
});

test("a quoted path an agent wrapped is left unlinked, whatever its upper piece", async () => {
  for (const [above, below] of [
    ['  open the folder named "garden', '  /core/x.gd" now'],
    ["  see '/home/fern/the old garden", "  /core/x.gd'"],
    ['  see "/home/fern/the garden', '  core dir/x.gd" now'],
  ] as const) {
    const links = await linksOf(`${above}\r\n${below}`, 35);
    expect(links.flat(), `${above}|${below}`).toEqual([]);
  }
  // An apostrophe opens no quote.
  expect((await linksOf("  these are all of the dogs' toys\r\n  /core/x.gd isn't one", 35)).flat()).toHaveLength(1);
});

test("a wrapped path stays unlinked when only one of its rows is repainted", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  screen.geometry(30, 3);
  screen.parse("short\r\n  /shots/a.png");
  await Bun.sleep(60);
  screen.parse("\x1b[1;1Hsaved to /home/fern/garden/x");
  await Bun.sleep(60);
  const covered = frames.at(-1);
  screen.parse("\x1b[1;1H\x1b[2Kshort");
  await Bun.sleep(60);
  const uncovered = frames.at(-1);
  screen.clear();
  assert(covered?.type === "desk.terminal.rows");
  expect(covered.rows.find(row => row.index === 1)).toMatchObject({ index: 1 });
  expect(covered.rows.find(row => row.index === 1)?.links).toBeUndefined();
  assert(uncovered?.type === "desk.terminal.rows");
  expect(uncovered.rows.find(row => row.index === 1)?.links).toEqual([[2, 14, "/shots/a.png", "file"]]);
});

test("OSC 8 names a file by URI or path and wins over the text it covers", async () => {
  const osc = (uri: string, text: string) => `\x1b]8;;${uri}\x1b\\${text}\x1b]8;;\x1b\\`;
  expect(await linksOf([
    osc("file:///tmp/a%20b", "shot"), osc("/etc/hosts", "hosts"), osc("https://a.example", "/tmp/c.png"),
    `${osc("//nas/a.png", "/tmp/d.png")} ${osc("/", "/tmp/e.png")} ${osc("file:///tmp/%0a.png", "/tmp/f.png")}`,
  ].join("\r\n"))).toEqual([
    [[0, 4, "/tmp/a b", "file"]], [[0, 5, "/etc/hosts", "file"]], [[0, 10, "https://a.example"]], [],
  ]);
});

test("links that wrap over three or more rows keep one target", async () => {
  const path = "/srv/garden/renders/2026-12-24/dusk.png";
  const url = "https://a.example/garden/renders/dusk.png";
  expect(await linksOf(path, 12, 5)).toEqual([[[0, 12, path, "file"]], [[0, 12, path, "file"]], [[0, 12, path, "file"]], [[0, 3, path, "file"]], []]);
  expect(await linksOf(url, 12, 5)).toEqual([[[0, 12, url]], [[0, 12, url]], [[0, 12, url]], [[0, 5, url]], []]);
});

test("extracts soft-wrapped URLs across rows, respects scrolled viewportTop, and patches link-only changes", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  screen.geometry(20, 4);
  // Write a soft-wrapped URL spanning rows 0 and 1 (length 31 -> cols 4..20 on row 0, 0..15 on row 1)
  const wrapped = "https://example.com/long/path/1";
  screen.parse(`Go: ${wrapped}.`);
  await Bun.sleep(60);

  const grid = frames[0];
  assert(grid?.type === "desk.terminal.grid");
  expect(grid.links?.[0]).toEqual([[4, 20, wrapped]]);
  expect(grid.links?.[1]).toEqual([[0, 15, wrapped]]);

  // Link-only metadata change on row 2: write plain text first, then rewrite same text with OSC 8 link, then remove link.
  screen.parse("\x1b[3;1HClick");
  await Bun.sleep(55);
  const beforeCount = frames.length;
  screen.parse("\x1b[3;1H\x1b]8;;https://patched.example\x1b\\Click\x1b]8;;\x1b\\");
  await Bun.sleep(55);
  expect(frames.length).toBeGreaterThan(beforeCount);
  const addPatch = frames.at(-1);
  assert(addPatch?.type === "desk.terminal.rows");
  const row2Add = addPatch.rows.find(r => r.index === 2);
  expect(row2Add?.links).toEqual([[0, 5, "https://patched.example"]]);

  const removeCount = frames.length;
  screen.parse("\x1b[3;1HClick");
  await Bun.sleep(55);
  expect(frames.length).toBeGreaterThan(removeCount);
  const remPatch = frames.at(-1);
  assert(remPatch?.type === "desk.terminal.rows");
  const row2Rem = remPatch.rows.find(r => r.index === 2);
  expect(row2Rem).toBeDefined();
  expect(row2Rem?.links).toBeUndefined();

  // Push wrapped URL into scrollback, then scroll back up to verify viewportTop mapping.
  screen.parse("\x1b[4;1H\r\nline4\r\nline5\r\nline6\r\nline7");
  await Bun.sleep(55);
  screen.scroll(99);
  await Bun.sleep(55);
  const scrolled = frames.at(-1);
  assert(scrolled?.type === "desk.terminal.rows");
  expect(scrolled.rows.find(r => r.index === 0)?.links).toEqual([[4, 20, wrapped]]);
  expect(scrolled.rows.find(r => r.index === 1)?.links).toEqual([[0, 15, wrapped]]);
  screen.clear();
});

test("fresh geometry with resized=true holds pre-SIGWINCH replay until synchronized live redraw closes", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", m => frames.push(m));
  screen.geometry(120, 40, false, true);
  screen.parse("stale reflowed replay\r\n", true);
  await Bun.sleep(60);
  expect(frames).toBeEmpty();
  screen.parse("\x1b[?2026h\x1b[2J\x1b[Hclean redrawn screen\x1b[?2026l", false);
  await Bun.sleep(130);
  expect(frames).toHaveLength(1);
  const grid = frames[0];
  assert(grid?.type === "desk.terminal.grid");
  expect(grid.cols).toBe(120);
  expect(grid.rows).toBe(40);
  expect(decodeRow(120, grid.runs[0] ?? []).map(c => c.text).join("").trim()).toBe("clean redrawn screen");
  screen.clear();
});

test("revisiting a cached screen at matching geometry skips identical grid rebuilds and patches only changed rows", async () => {
  const frames: ScreenFrame[] = [];
  let firstGrids = 0;
  const screen = new TerminalScreen("desk", m => frames.push(m));
  screen.onFirstGrid = () => { firstGrids++; };
  screen.geometry(80, 24);
  screen.parse("line 0\r\nline 1\r\n");
  await Bun.sleep(60);
  expect(frames).toHaveLength(1);
  expect(frames[0]?.type).toBe("desk.terminal.grid");
  expect(firstGrids).toBe(1);

  // Park, revisit with identical content: cached repaint fires once, live refresh sends nothing yet still fires onFirstGrid.
  screen.park();
  screen.repaint();
  expect(frames).toHaveLength(2);
  expect(frames[1]?.type).toBe("desk.terminal.grid");
  screen.onFirstGrid = () => { firstGrids++; };
  screen.geometry(80, 24);
  screen.parse("line 0\r\nline 1\r\n", true);
  await Bun.sleep(60);
  expect(frames).toHaveLength(2);
  expect(firstGrids).toBe(2);

  // Park again, revisit with 1 changed row: live refresh patches only the changed row via desk.terminal.rows.
  screen.park();
  screen.repaint();
  expect(frames).toHaveLength(3);
  screen.onFirstGrid = () => { firstGrids++; };
  screen.geometry(80, 24);
  screen.parse("line 0\r\nline 1 updated\r\n", true);
  await Bun.sleep(60);
  expect(frames).toHaveLength(4);
  const patch = frames[3];
  assert(patch?.type === "desk.terminal.rows");
  expect(patch.rows.map(r => r.index)).toEqual([1]);
  expect(firstGrids).toBe(3);
  screen.clear();
});

test("multi-block synchronized post-resize redraws settle into one frame and keep cached revisits flicker-free", async () => {
  const frames: ScreenFrame[] = [];
  let firstGrids = 0;
  const screen = new TerminalScreen("desk", m => frames.push(m));
  try {
    // Cold resize: pre-SIGWINCH paint followed by three separate CSI ? 2026 h..l blocks (banner, middle, final)
    // with a ~45 ms gap before the final block must emit only the final settled grid.
    screen.onFirstGrid = () => { firstGrids++; };
    screen.geometry(120, 40, false, true);
    screen.parse("stale 200x120 paint\r\n", true);
    screen.parse("\x1b[?2026h\x1b[2J\x1b[Hbanner scrollback\x1b[?2026l", false);
    await Bun.sleep(20);
    screen.parse("\x1b[?2026h\x1b[2J\x1b[Hmiddle history\x1b[?2026l", false);
    await Bun.sleep(45);
    screen.parse("\x1b[?2026h\x1b[2J\x1b[Hfinal live viewport\x1b[?2026l", false);
    await Bun.sleep(150);
    expect(frames).toHaveLength(1);
    const grid = frames[0];
    assert(grid?.type === "desk.terminal.grid");
    expect(decodeRow(120, grid.runs[0] ?? []).map(c => c.text).join("").trim()).toBe("final live viewport");
    expect(firstGrids).toBe(1);

    // Cached revisit whose host reverted to default size and replays the same 3-block redraw:
    // repaint shows the cached grid immediately, and the settled redraw diffs to zero extra frames.
    screen.park();
    screen.repaint();
    expect(frames).toHaveLength(2);
    screen.onFirstGrid = () => { firstGrids++; };
    screen.geometry(120, 40, false, true);
    screen.parse("stale 200x120 paint\r\n", true);
    screen.parse("\x1b[?2026h\x1b[2J\x1b[Hbanner scrollback\x1b[?2026l", false);
    await Bun.sleep(20);
    screen.parse("\x1b[?2026h\x1b[2J\x1b[Hmiddle history\x1b[?2026l", false);
    await Bun.sleep(45);
    screen.parse("\x1b[?2026h\x1b[2J\x1b[Hfinal live viewport\x1b[?2026l", false);
    await Bun.sleep(150);
    expect(frames).toHaveLength(2);
    expect(firstGrids).toBe(2);
  } finally {
    screen.clear();
  }
});
