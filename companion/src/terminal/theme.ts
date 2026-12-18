import { closeSync, constants, fstatSync, openSync, readSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { isDeepStrictEqual } from "node:util";
import { join } from "node:path";
import type { newEngine } from "../ovis/ghostty";
import { MAX_OMARCHY_THEME_BYTES, omarchyTheme, type OmarchyTheme } from "../ovis/protocol";
import { configDirectory } from "../platform/config";

// Keep the last valid palette across attachments. Once state is in use, a missing
// directory is a swap, not a reason to briefly show an old config theme.
export function localTheme() {
  const path = "omarchy/current/theme/colors.toml";
  const state = join(process.env.XDG_STATE_HOME || join(homedir(), ".local/state"), path);
  const config = join(configDirectory(process.env), path);
  let current: OmarchyTheme["colors"] | undefined;
  let usingState = false;
  return () => {
    const primary = readTheme(state);
    if (primary) usingState = true;
    const colors = primary === null && !usingState ? readTheme(config) : primary;
    if (colors && !isDeepStrictEqual(colors, current)) current = colors;
    return current;
  };
}

function readTheme(file: string) {
  try {
    if (!statSync(file, { throwIfNoEntry: false })?.isFile()) return null;
    const fd = openSync(file, constants.O_RDONLY | constants.O_NONBLOCK);
    try {
      const stat = fstatSync(fd);
      if (!stat.isFile() || !stat.size || stat.size > MAX_OMARCHY_THEME_BYTES) return;
      const bytes = Buffer.alloc(stat.size + 1);
      if (readSync(fd, bytes) !== stat.size) return;
      return omarchyTheme(Bun.TOML.parse(bytes.subarray(0, stat.size)), "")?.colors;
    } finally { closeSync(fd); }
  } catch {
    // Missing, unreadable or mid-swap. Never replace good colors with partial ones.
    return;
  }
}

const packed = (hex: string) => parseInt(hex.slice(1), 16);
function rgb(hex: string) {
  const n = packed(hex);
  return [n >> 16, n >> 8 & 255, n & 255] as const;
}

export function applyTheme(engine: ReturnType<typeof newEngine>, c: OmarchyTheme["colors"]) {
  // Match the fork's omarchyTheme terminal mapping; Ghostty owns indices 16–255.
  const ansi = [c.background, c.red, c.green, c.yellow, c.blue, c.magenta, c.cyan, c.foreground,
    c.muted, c.bright_red, c.bright_green, c.bright_yellow, c.bright_blue, c.bright_magenta, c.bright_cyan, c.bright_foreground];
  engine.setColors({ foreground: rgb(c.foreground), background: rgb(c.background), cursor: rgb(c.bright_foreground),
    palette: engine.palette().map((color, i) => rgb(ansi[i] ?? color)) });
  return { fg: packed(c.foreground), bg: packed(c.background), cursor: packed(c.bright_foreground) };
}
