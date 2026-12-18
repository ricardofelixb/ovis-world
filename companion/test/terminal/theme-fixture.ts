import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

export const light = `mode = "light"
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
export const dark = light.replace("light", "dark").replace("eff1f5", "101820").replace("4c4f69", "e1e9ed")
  .replace("303446", "ffffff").replace("D20F39", "ff8888");

export function device() {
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
