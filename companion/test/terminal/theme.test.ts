import { expect, spyOn, test } from "bun:test";
import assert from "node:assert/strict";
import { renameSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { omarchyThemePaths } from "../../src/platform/config";
import { TerminalScreen, type CompactRun, type ScreenFrame } from "../../src/terminal/screen";
import { localTheme } from "../../src/terminal/theme";
import { dark, device, light } from "./theme-fixture";

function rowCells(cols: number, runs: CompactRun[]) {
  const cells = Array.from({ length: cols }, () => ({ text: "", fg: null as number | null, bg: null as number | null }));
  for (const [x, text, fg = null, bg = null, , w = 0] of runs) {
    if (w > 0) cells[x] = { text, fg, bg };
    else { let col = x; for (const ch of text) cells[col++] = { text: ch, fg, bg }; }
  }
  return cells;
}

test("the viewer's first Codex grid uses Omarchy defaults and ANSI without remapping RGB or 253", async () => {
  using local = device();
  await Bun.write(local.state, light);
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("remote", frame => frames.push(frame));
  try {
    screen.geometry(128, 45);
    const ansi = [0xeff1f5, 0xd20f39, 0x40a02b, 0xdf8e1d, 0x1e66f5, 0xea76cb, 0x179299, 0x4c4f69,
      0x8c8fa1, 0xa00001, 0xa00002, 0xa00003, 0xa00004, 0xa00005, 0xa00006, 0x303446];
    screen.parse("\x1b[48;2;226;229;235mA\x1b[48;5;253mB\x1b[0m" + ansi.map((_, i) => `\x1b[38;5;${i}mC`).join(""));
    await Bun.sleep(60);
    const grid = frames[0];
    assert(grid?.type === "desk.terminal.grid");
    const cells = rowCells(grid.cols, grid.runs[0]!);
    expect(grid.defaults).toEqual({ fg: 0x4c4f69, bg: 0xeff1f5, cursor: 0x303446 });
    expect(cells[0]).toMatchObject({ fg: null, bg: 0xe2e5eb });
    expect(cells[1]).toMatchObject({ fg: null, bg: 0xdadada });
    expect(cells.slice(2, 18).map(c => c.fg)).toEqual(ansi);
    screen.parse("D");
    await Bun.sleep(55);
    expect(frames[1]).toMatchObject({ type: "desk.terminal.rows", seq: 2, defaults: grid.defaults });
  } finally { screen.clear(); }
});

test("a directory swap repaints idle scrollback once, after pressure drains, without resetting keyboard modes", async () => {
  using local = device();
  await Bun.write(local.config, dark);
  await Bun.write(local.state, light);
  const frames: ScreenFrame[] = [];
  let blocked = false, ready = 0;
  const screen = new TerminalScreen("remote", frame => frames.push(frame), () => blocked);
  screen.onFirstGrid = () => ready++;
  try {
    screen.geometry(8, 2);
    screen.parse("\x1b[?1h\x1b[31mA\x1b[38;2;210;15;57mB\x1b[0;48;5;253mC\x1b[0m\r\n2\r\n3\r\n4");
    screen.scroll(99);
    await Bun.sleep(60);
    const first = frames[0];
    assert(first?.type === "desk.terminal.grid");
    expect(first.defaults?.bg).toBe(0xeff1f5);
    expect(rowCells(first.cols, first.runs[0]!)[0]).toMatchObject({ text: "A", fg: 0xd20f39 });
    renameSync(dirname(local.state), dirname(local.state) + ".old");
    await Bun.sleep(600);
    await Bun.write(local.state, dark.replace("#ff8888", "red"));
    await Bun.sleep(600);
    await Bun.write(local.state, dark + " ".repeat(16384));
    await Bun.sleep(600);
    expect(frames).toHaveLength(1);
    blocked = true;
    await Bun.write(local.state, dark);
    await Bun.sleep(650);
    expect(frames).toHaveLength(1);
    blocked = false;
    await Bun.sleep(120);
    const grid = frames[1];
    assert(grid?.type === "desk.terminal.grid");
    expect(grid.seq).toBe(2);
    expect(grid.defaults).toEqual({ fg: 0xe1e9ed, bg: 0x101820, cursor: 0xffffff });
    const cells = rowCells(grid.cols, grid.runs[0]!);
    expect(cells[0]).toMatchObject({ text: "A", fg: 0xff8888 });
    expect(cells[1]).toMatchObject({ text: "B", fg: 0xd20f39 });
    expect(cells[2]).toMatchObject({ text: "C", bg: 0xdadada });
    expect(screen.encode({ key: "Up", text: "", shift: false, ctrl: false, alt: false })).toBe("\x1bOA");
    screen.scroll(0);
    await Bun.sleep(600);
    expect(frames).toHaveLength(3);
    expect(frames[2]).toMatchObject({ type: "desk.terminal.rows", seq: 3, defaults: grid.defaults });
    expect(ready).toBe(1);
  } finally { screen.clear(); }
});

test("unchanged theme file skips TOML parsing on repeated polls", async () => {
  using local = device();
  await Bun.write(local.state, light);
  const parseSpy = spyOn(Bun.TOML, "parse");
  try {
    const read = localTheme();
    const first = read();
    const second = read();
    const third = read();
    expect(first).toBeDefined();
    expect(second).toBe(first);
    expect(third).toBe(first);
    expect(parseSpy).toHaveBeenCalledTimes(1);
  } finally { parseSpy.mockRestore(); }
});

test("no usable theme keeps the old fallback; a new config theme never grants first paint on a silent pane", async () => {
  using local = device();
  const frames: ScreenFrame[] = [];
  const screen = new TerminalScreen("remote", frame => frames.push(frame));
  try {
    screen.geometry(8, 2);
    screen.parse("X");
    await Bun.sleep(60);
    expect(JSON.stringify(frames[0])).not.toContain("defaults");
    screen.clear();
    screen.geometry(8, 2);
    await Bun.write(local.config, light);
    await Bun.sleep(650);
    expect(frames).toHaveLength(2);
    screen.parse("Y");
    await Bun.sleep(60);
    expect(frames[2]).toMatchObject({ type: "desk.terminal.grid", defaults: { bg: 0xeff1f5 } });
  } finally { screen.clear(); }
});

test("Omarchy theme lookup is Linux-only and follows XDG state and config homes", () => {
  const file = "omarchy/current/theme/colors.toml";
  const env = { XDG_STATE_HOME: "/x/state", XDG_CONFIG_HOME: "/x/config", APPDATA: "C:/AppData" };
  expect(omarchyThemePaths(env, "win32")).toBeNull();
  expect(omarchyThemePaths(env, "darwin")).toBeNull();
  expect(omarchyThemePaths(env, "linux")).toEqual({ state: join("/x/state", file), config: join("/x/config", file) });
  expect(omarchyThemePaths({}, "linux")).toEqual({
    state: join(homedir(), ".local/state", file), config: join(homedir(), ".config", file),
  });
});

test("without Omarchy paths the local theme never reads files and stays unset", async () => {
  using local = device();
  await Bun.write(local.state, light);
  await Bun.write(local.config, dark);
  const read = localTheme(null);
  expect(read()).toBeUndefined();
  expect(read()).toBeUndefined();
});
