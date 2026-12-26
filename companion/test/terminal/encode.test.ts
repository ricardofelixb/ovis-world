import { expect, test } from "bun:test";
import assert from "node:assert/strict";
import { encodeTerminalKey, encodeTerminalWheel, type TerminalInputModes } from "../../src/terminal/encode";
import { TerminalScreen, type ScreenFrame } from "../../src/terminal/screen";

const baseModes: TerminalInputModes = {
  altScreen: false, appCursor: false, kittyFlags: 0, modifyOtherKeys: false, mouse: "none", mouseFormat: "x10",
};
const key = (k: string, mods: Partial<{ text: string; shift: boolean; ctrl: boolean; alt: boolean }> = {}) => ({
  key: k, text: mods.text ?? "", shift: mods.shift ?? false, ctrl: mods.ctrl ?? false, alt: mods.alt ?? false,
});

test("encodes legacy xterm, modifyOtherKeys, appCursor and Kitty keyboard modes", () => {
  // Legacy named keys and modifiers
  expect(encodeTerminalKey(baseModes, key("Up"))).toBe("\x1b[A");
  expect(encodeTerminalKey({ ...baseModes, appCursor: true }, key("Up"))).toBe("\x1bOA");
  expect(encodeTerminalKey({ ...baseModes, appCursor: true }, key("Home"))).toBe("\x1bOH");
  expect(encodeTerminalKey({ ...baseModes, appCursor: true }, key("Up", { shift: true }))).toBe("\x1b[1;2A");
  expect(encodeTerminalKey(baseModes, key("Delete", { ctrl: true }))).toBe("\x1b[3;5~");
  expect(encodeTerminalKey(baseModes, key("Enter", { shift: true }), "pi")).toBe("\x1b[13;2u");
  expect(encodeTerminalKey(baseModes, key("Enter", { shift: true }), "claude")).toBe("\x1b\r");
  expect(encodeTerminalKey(baseModes, key("Enter", { ctrl: true }))).toBe("\x1b[27;5;13~");
  expect(encodeTerminalKey(baseModes, key("Enter", { alt: true }))).toBe("\x1b\r");
  expect(encodeTerminalKey(baseModes, key("Tab", { shift: true }))).toBe("\x1b[Z");
  expect(encodeTerminalKey(baseModes, key("Tab", { ctrl: true }))).toBe("\x1b[27;5;9~");
  expect(encodeTerminalKey(baseModes, key("Backspace"))).toBe("\x7f");
  expect(encodeTerminalKey(baseModes, key("Backspace", { ctrl: true }))).toBe("\x17");
  expect(encodeTerminalKey(baseModes, key("Backspace", { ctrl: true, alt: true }))).toBe("\x1b\b");
  expect(encodeTerminalKey(baseModes, key("Escape"))).toBe("\x1b");
  expect(encodeTerminalKey(baseModes, key("Escape", { alt: true }))).toBe("\x1b\x1b");
  expect(encodeTerminalKey(baseModes, key("Escape", { ctrl: true }))).toBe("\x1b[27;5;27~");

  // Legacy Ctrl/Alt ASCII chords including plain-only C0 and CSI u punctuation
  expect(encodeTerminalKey(baseModes, key("c", { ctrl: true }))).toBe("\x03");
  expect(encodeTerminalKey(baseModes, key("C", { ctrl: true, shift: true }))).toBe("\x03");
  expect(encodeTerminalKey(baseModes, key("i", { ctrl: true }))).toBe("\t");
  expect(encodeTerminalKey(baseModes, key("i", { ctrl: true, shift: true }))).toBe("\x1b[105;6u");
  expect(encodeTerminalKey(baseModes, key("m", { ctrl: true }))).toBe("\r");
  expect(encodeTerminalKey(baseModes, key("[", { ctrl: true }))).toBe("\x1b");
  expect(encodeTerminalKey(baseModes, key("[", { ctrl: true, alt: true }))).toBe("\x1b[91;7u");
  expect(encodeTerminalKey(baseModes, key("`", { ctrl: true }))).toBe("\x00");
  expect(encodeTerminalKey(baseModes, key("`", { ctrl: true, shift: true }))).toBe("\x1b[96;6u");
  expect(encodeTerminalKey(baseModes, key(" ", { ctrl: true }))).toBe("\x00");
  expect(encodeTerminalKey(baseModes, key("2", { ctrl: true }))).toBe("\x00");
  expect(encodeTerminalKey(baseModes, key("6", { ctrl: true }))).toBe("\x1e");
  expect(encodeTerminalKey(baseModes, key("8", { ctrl: true }))).toBe("\x7f");
  expect(encodeTerminalKey(baseModes, key("0", { ctrl: true }))).toBe("0");
  expect(encodeTerminalKey(baseModes, key("-", { ctrl: true }))).toBe("\x1b[45;5u");
  expect(encodeTerminalKey(baseModes, key("b", { alt: true }))).toBe("\x1bb");
  expect(encodeTerminalKey(baseModes, key("b", { alt: true, shift: true }))).toBe("\x1bB");
  expect(encodeTerminalKey(baseModes, key("2", { alt: true, shift: true }))).toBe("\x1b@");

  // xterm modifyOtherKeys level 2 (CSI >4;2m) before legacy fallback, superseded by Kitty
  const mok2: TerminalInputModes = { ...baseModes, modifyOtherKeys: true };
  expect(encodeTerminalKey(mok2, key("a", { ctrl: true, shift: true }))).toBe("\x1b[27;6;97~");
  expect(encodeTerminalKey(mok2, key("a", { alt: true, shift: true }))).toBe("\x1b[27;4;65~");
  expect(encodeTerminalKey(mok2, key("i", { ctrl: true }))).toBe("\x1b[27;5;105~");
  expect(encodeTerminalKey(mok2, key("Tab", { shift: true }))).toBe("\x1b[27;2;9~");
  expect(encodeTerminalKey(mok2, key("Backspace", { alt: true }))).toBe("\x1b[27;3;127~");
  expect(encodeTerminalKey(mok2, key("Enter", { alt: true }))).toBe("\x1b[27;3;13~");
  expect(encodeTerminalKey({ ...mok2, kittyFlags: 1 }, key("a", { ctrl: true, shift: true }))).toBe("\x1b[97;6u");

  // Kitty protocol flags: disambiguate (1), events (2), alternates (4), report-all (8)
  const kitty1: TerminalInputModes = { ...baseModes, appCursor: true, kittyFlags: 1 };
  expect(encodeTerminalKey(kitty1, key("Up"))).toBe("\x1b[A");
  expect(encodeTerminalKey(kitty1, key("Escape"))).toBe("\x1b[27u");
  expect(encodeTerminalKey(kitty1, key("Tab"))).toBe("\t");
  expect(encodeTerminalKey(kitty1, key("Tab", { shift: true }))).toBe("\x1b[9;2u");
  expect(encodeTerminalKey(kitty1, key("i", { ctrl: true }))).toBe("\x1b[105;5u");
  expect(encodeTerminalKey({ ...baseModes, kittyFlags: 2 }, key("Up"))).toBe("\x1b[1;1:1A");
  expect(encodeTerminalKey({ ...baseModes, kittyFlags: 4 }, key("a", { alt: true, shift: true }))).toBe("\x1b[97:65;4u");
  expect(encodeTerminalKey({ ...baseModes, kittyFlags: 4 }, key("a", { ctrl: true, shift: true }))).toBe("\x1b[97;6u");
  expect(encodeTerminalKey({ ...baseModes, kittyFlags: 8 }, key("Tab"))).toBe("\x1b[9u");
  expect(encodeTerminalKey({ ...baseModes, kittyFlags: 8 }, key("Backspace"))).toBe("\x1b[127u");
  expect(encodeTerminalKey({ ...baseModes, kittyFlags: 31 }, key("Home", { ctrl: true }))).toBe("\x1b[1;5:1H");
});

test("encodes mouse wheel formats and drops out-of-grid and non-ASCII X10 coordinates", () => {
  const wheel = (delta: number, col = 10, row = 5, mods: Partial<{ shift: boolean; ctrl: boolean; alt: boolean }> = {}) => ({
    delta, col, row, shift: mods.shift ?? false, ctrl: mods.ctrl ?? false, alt: mods.alt ?? false,
  });
  expect(encodeTerminalWheel({ ...baseModes, mouse: "x10", mouseFormat: "x10" }, wheel(1), 80, 24, 80, 24, 10, 20)).toBeUndefined();
  expect(encodeTerminalWheel({ ...baseModes, mouse: "normal", mouseFormat: "sgr" }, wheel(1), 80, 24, 80, 24, 10, 20)).toBe("\x1b[<64;11;6M");
  expect(encodeTerminalWheel({ ...baseModes, mouse: "normal", mouseFormat: "sgr" }, wheel(-1, 10, 5, { shift: true, ctrl: true, alt: true }), 80, 24, 80, 24, 10, 20))
    .toBe("\x1b[<93;11;6M");
  expect(encodeTerminalWheel({ ...baseModes, mouse: "normal", mouseFormat: "sgrPixels" }, wheel(1, 2, 3), 80, 24, 80, 24, 10, 20))
    .toBe("\x1b[<64;20;60M");
  expect(encodeTerminalWheel({ ...baseModes, mouse: "normal", mouseFormat: "urxvt" }, wheel(1, 10, 5), 80, 24, 80, 24, 10, 20))
    .toBe("\x1b[96;11;6M");
  expect(encodeTerminalWheel({ ...baseModes, mouse: "normal", mouseFormat: "x10" }, wheel(1, 0, 0), 200, 24, 200, 24, 10, 20))
    .toBe("\x1b[M`!!");
  expect(encodeTerminalWheel({ ...baseModes, mouse: "normal", mouseFormat: "x10" }, wheel(1, 95, 5), 200, 24, 200, 24, 10, 20))
    .toBeUndefined();
  expect(encodeTerminalWheel({ ...baseModes, mouse: "normal", mouseFormat: "utf8" }, wheel(1, 95, 5), 200, 24, 200, 24, 10, 20))
    .toBe("\x1b[M`\u0080&");
  expect(encodeTerminalWheel({ ...baseModes, mouse: "normal", mouseFormat: "sgr" }, wheel(1, 101, 5), 132, 24, 80, 24, 10, 20))
    .toBeUndefined();
  expect(encodeTerminalWheel({ ...baseModes, altScreen: true, appCursor: true }, wheel(2), 80, 24, 80, 24, 10, 20))
    .toBe("\x1bOA\x1bOA");
});

test("TerminalScreen tracks modifyOtherKeys, last-wins mouse format, DECCOLM bounds, resets and cursor shapes", async () => {
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("desk", f => frames.push(f));
  const wheel = (col = 10, row = 5) => ({ delta: 1, col, row, shift: false, ctrl: false, alt: false });
  try {
    screen.geometry(80, 10);
    // Split DECCKM escape sequence invalidates cached modes without waiting for flush.
    expect(screen.encode(key("Up"))).toBe("\x1b[A");
    screen.parse("\x1b[?1");
    expect(screen.encode(key("Up"))).toBe("\x1b[A");
    screen.parse("h");
    expect(screen.encode(key("Up"))).toBe("\x1bOA");

    // Split modifyOtherKeys enable/disable (tmux extended keys) and soft/hard reset.
    screen.parse("\x1b[>4;");
    expect(screen.encode(key("a", { ctrl: true, shift: true }))).toBe("\x01");
    screen.parse("2m");
    expect(screen.encode(key("a", { ctrl: true, shift: true }))).toBe("\x1b[27;6;97~");
    expect(screen.encode(key("i", { ctrl: true }))).toBe("\x1b[27;5;105~");
    // ESC ( c designates G0 charset, not RIS.
    screen.parse("\x1b(c");
    expect(screen.encode(key("a", { ctrl: true, shift: true }))).toBe("\x1b[27;6;97~");
    // Disabling modifyOtherKeys via split CSI >4;0m, CSI >4n, or DECSTR restores legacy Ctrl bytes.
    screen.parse("\x1b[>4;");
    screen.parse("0m");
    expect(screen.encode(key("a", { ctrl: true, shift: true }))).toBe("\x01");
    screen.parse("\x1b[>4;2m");
    expect(screen.encode(key("c", { ctrl: true }))).toBe("\x1b[27;5;99~");
    screen.parse("\x1b[>4");
    screen.parse("n");
    expect(screen.encode(key("c", { ctrl: true }))).toBe("\x03");
    screen.parse("\x1b[>4;2m\x1b[!p");
    expect(screen.encode(key("a", { ctrl: true, shift: true }))).toBe("\x01");

    // Enabling Kitty keyboard protocol immediately overrides legacy SS3 and Ctrl+i.
    screen.parse("\x1b[>4;2m\x1b[>1u");
    expect(screen.encode(key("Up"))).toBe("\x1b[A");
    expect(screen.encode(key("a", { ctrl: true, shift: true }))).toBe("\x1b[97;6u");
    // Full terminal reset clears Kitty, modifyOtherKeys and appCursor immediately.
    screen.parse("\x1bc");
    expect(screen.encode(key("Up"))).toBe("\x1b[A");
    expect(screen.encode(key("a", { ctrl: true, shift: true }))).toBe("\x01");
    expect(screen.encode(key("i", { ctrl: true }))).toBe("\t");

    // Active mouse format follows last-enabled mode, not fixed bit priority.
    screen.parse("\x1b[?1000h\x1b[?1016h");
    expect(screen.encodeWheel(wheel())).toBe("\x1b[<64;100;100M");
    screen.parse("\x1b[?1006h");
    expect(screen.encodeWheel(wheel())).toBe("\x1b[<64;11;6M");
    screen.parse("\x1b[?1015h");
    expect(screen.encodeWheel(wheel())).toBe("\x1b[96;11;6M");
    screen.parse("\x1b[?1015l");
    expect(screen.encodeWheel(wheel())).toBe("\x1b[M`+&");
    // XTSAVE/XTRESTORE preserves active mouse format across disable/re-enable.
    screen.parse("\x1b[?1006h\x1b[?1006s\x1b[?1006l\x1b[?1006r");
    expect(screen.encodeWheel(wheel())).toBe("\x1b[<64;11;6M");
    screen.parse("\x1bc");

    // DECSCUSR cursor shapes, blink state, hiding and wide-glyph tail detection.
    screen.parse("星\x1b[5 q\x1b[1;2H");
    await Bun.sleep(55);
    const wideTail = frames.at(-1);
    assert(wideTail?.type === "desk.terminal.grid");
    expect(wideTail.cursor).toEqual({ visible: true, x: 1, y: 0, style: "bar", blinking: true, wideTail: true });

    screen.parse("\x1b[4 q\x1b[1;1H");
    await Bun.sleep(55);
    const wideHead = frames.at(-1);
    assert(wideHead?.type === "desk.terminal.rows");
    expect(wideHead.cursor).toEqual({ visible: true, x: 0, y: 0, style: "underline", blinking: false, wideTail: false });

    // Moving back onto the wide tail on an incremental rows patch still sets wideTail.
    screen.parse("\x1b[1;2H");
    await Bun.sleep(55);
    const wideTailPatch = frames.at(-1);
    assert(wideTailPatch?.type === "desk.terminal.rows");
    expect(wideTailPatch.cursor).toEqual({ visible: true, x: 1, y: 0, style: "underline", blinking: false, wideTail: true });

    screen.parse("\x1b[?25l");
    await Bun.sleep(55);
    const hidden = frames.at(-1);
    assert(hidden?.type === "desk.terminal.rows");
    expect(hidden.cursor.visible).toBe(false);
    expect(hidden.cursor.wideTail).toBe(false);

    // Park + reattach rebuilds the engine and clears stale cached modes.
    screen.parse("\x1b[?1h\x1b[>4;2m\x1b[?1000h\x1b[?1006h");
    expect(screen.encode(key("Up"))).toBe("\x1bOA");
    expect(screen.encode(key("a", { ctrl: true, shift: true }))).toBe("\x1b[27;6;97~");
    screen.park();
    screen.geometry(80, 10);
    expect(screen.encode(key("Up"))).toBe("\x1b[A");
    expect(screen.encode(key("a", { ctrl: true, shift: true }))).toBe("\x01");

    // DECCOLM switching a 132-col pane to 80 cols drops wheel events past live grid bounds.
    screen.clear();
    screen.geometry(132, 10);
    screen.parse("\x1b[?40h\x1b[?3l\x1b[?1000h\x1b[?1006h");
    expect(screen.encodeWheel(wheel(79, 5))).toBe("\x1b[<64;80;6M");
    expect(screen.encodeWheel(wheel(101, 5))).toBeUndefined();
  } finally {
    screen.clear();
  }
});
