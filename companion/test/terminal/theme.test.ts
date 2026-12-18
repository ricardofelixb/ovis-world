import { expect, test } from "bun:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { TerminalScreen, type ScreenFrame } from "../../src/terminal/screen";

const light = `mode = "light"
background = "#eff1f5"
dark_background = "#e6e9ef"
foreground = "#4c4f69"
bright_foreground = "#303446"
muted = "#8c8fa1"
accent = "#1e66f5"
selection = "#ccd0da"
red = "#D20F39"
green = "#40a02b"
yellow = "#df8e1d"
blue = "#1e66f5"
magenta = "#ea76cb"
cyan = "#179299"
bright_red = "#a00001"
bright_green = "#a00002"
bright_yellow = "#a00003"
bright_blue = "#a00004"
bright_magenta = "#a00005"
bright_cyan = "#a00006"
`;

function device() {
  const dir = mkdtempSync(join(tmpdir(), "world-theme-"));
  const { XDG_STATE_HOME, XDG_CONFIG_HOME } = process.env;
  const state = process.env.XDG_STATE_HOME = join(dir, "state");
  const config = process.env.XDG_CONFIG_HOME = join(dir, "config");
  const path = "omarchy/current/theme/colors.toml";
  return { state: join(state, path), config: join(config, path), [Symbol.dispose]() {
    if (XDG_STATE_HOME === undefined) delete process.env.XDG_STATE_HOME;
    else process.env.XDG_STATE_HOME = XDG_STATE_HOME;
    if (XDG_CONFIG_HOME === undefined) delete process.env.XDG_CONFIG_HOME;
    else process.env.XDG_CONFIG_HOME = XDG_CONFIG_HOME;
    rmSync(dir, { recursive: true, force: true });
  } };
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
    expect(grid).toMatchObject({ defaults: { fg: 0x4c4f69, bg: 0xeff1f5, cursor: 0x303446 } });
    expect(grid.cells[0]).toMatchObject({ fg: null, bg: 0xe2e5eb });
    expect(grid.cells[1]).toMatchObject({ fg: null, bg: 0xdadada });
    expect(grid.cells.slice(2, 18).map(c => c.fg)).toEqual(ansi);
    screen.parse("D");
    await Bun.sleep(55);
    expect(frames[1]).toMatchObject({ type: "desk.terminal.rows", seq: 2, defaults: { fg: 0x4c4f69, bg: 0xeff1f5, cursor: 0x303446 } });
  } finally { screen.clear(); }
});
