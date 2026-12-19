import { closeSync, constants, fstatSync, openSync, readSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { isDeepStrictEqual } from "node:util";
import { join } from "node:path";
import type { newEngine } from "../ovis/ghostty";
import { configDirectory } from "../platform/config";

export const OMARCHY_COLOR_KEYS = [
  "background", "dark_background", "foreground", "bright_foreground", "accent", "selection", "muted",
  "red", "yellow", "green", "cyan", "blue", "magenta",
  "bright_red", "bright_yellow", "bright_green", "bright_cyan", "bright_blue", "bright_magenta",
] as const;

export type OmarchyColorKey = (typeof OMARCHY_COLOR_KEYS)[number];

export interface OmarchyTheme {
  name: string;
  mode: "dark" | "light";
  colors: Record<OmarchyColorKey, string>;
}

/** The largest colors.toml accepted: Omarchy themes are under 1 KB. */
export const MAX_OMARCHY_THEME_BYTES = 16 * 1024;

const HEX = /^#[0-9a-f]{6}$/i;

/** Parse a colors.toml mapping into a validated OmarchyTheme, or null if any color is missing or malformed. */
export function omarchyTheme(raw: unknown, name: unknown): OmarchyTheme | null {
  if (typeof raw !== "object" || raw === null) return null;
  const record = raw as Record<string, unknown>;
  const colors = {} as Record<OmarchyColorKey, string>;
  for (const key of OMARCHY_COLOR_KEYS) {
    const value = record[key];
    if (typeof value !== "string" || !HEX.test(value)) return null;
    colors[key] = value.toLowerCase();
  }
  const label = typeof name === "string" ? name.trim().slice(0, 64) : "";
  return { name: label, mode: record["mode"] === "light" ? "light" : "dark", colors };
}

type ThemeCache = { mtimeMs: number; ctimeMs: number; size: number; ino: number; colors: OmarchyTheme["colors"] | undefined };

// Keep the last valid palette across attachments. Once state is in use, a missing
// directory is a swap, not a reason to briefly show an old config theme.
export function localTheme() {
  const path = "omarchy/current/theme/colors.toml";
  const state = join(process.env.XDG_STATE_HOME || join(homedir(), ".local/state"), path);
  const config = join(configDirectory(process.env), path);
  const cache = new Map<string, ThemeCache>();
  let current: OmarchyTheme["colors"] | undefined;
  let usingState = false;
  return () => {
    const primary = readTheme(state, cache);
    if (primary) usingState = true;
    const colors = primary === null && !usingState ? readTheme(config, cache) : primary;
    if (colors && colors !== current && !isDeepStrictEqual(colors, current)) current = colors;
    return current;
  };
}

function readTheme(file: string, cache: Map<string, ThemeCache>) {
  try {
    const st = statSync(file, { throwIfNoEntry: false });
    if (!st?.isFile()) {
      cache.delete(file);
      return null;
    }
    const hit = cache.get(file);
    if (hit && hit.mtimeMs === st.mtimeMs && hit.ctimeMs === st.ctimeMs && hit.size === st.size && hit.ino === st.ino) {
      return hit.colors;
    }
    const fd = openSync(file, constants.O_RDONLY | constants.O_NONBLOCK);
    try {
      const stat = fstatSync(fd);
      if (!stat.isFile() || !stat.size || stat.size > MAX_OMARCHY_THEME_BYTES) {
        cache.set(file, { mtimeMs: stat.mtimeMs, ctimeMs: stat.ctimeMs, size: stat.size, ino: stat.ino, colors: undefined });
        return;
      }
      const bytes = Buffer.alloc(stat.size + 1);
      if (readSync(fd, bytes) !== stat.size) return;
      const colors = omarchyTheme(Bun.TOML.parse(bytes.subarray(0, stat.size)), "")?.colors;
      cache.set(file, { mtimeMs: stat.mtimeMs, ctimeMs: stat.ctimeMs, size: stat.size, ino: stat.ino, colors });
      return colors;
    } finally { closeSync(fd); }
  } catch {
    // Missing, unreadable or mid-swap. Never replace good colors with partial ones.
    cache.delete(file);
    return;
  }
}

const packed = (hex: string) => parseInt(hex.slice(1), 16);
function rgb(hex: string) {
  const n = packed(hex);
  return [n >> 16, n >> 8 & 255, n & 255] as const;
}

export function applyTheme(engine: ReturnType<typeof newEngine>, c: OmarchyTheme["colors"]) {
  // Map Omarchy theme colors to ANSI indices 0–15; Ghostty owns indices 16–255.
  const ansi = [c.background, c.red, c.green, c.yellow, c.blue, c.magenta, c.cyan, c.foreground,
    c.muted, c.bright_red, c.bright_green, c.bright_yellow, c.bright_blue, c.bright_magenta, c.bright_cyan, c.bright_foreground];
  engine.setColors({ foreground: rgb(c.foreground), background: rgb(c.background), cursor: rgb(c.bright_foreground),
    palette: engine.palette().map((color, i) => rgb(ansi[i] ?? color)) });
  return { fg: packed(c.foreground), bg: packed(c.background), cursor: packed(c.bright_foreground) };
}
