import { homedir } from "node:os";
import { isAbsolute, join } from "node:path";

export function configDirectory(env: Record<string, string | undefined>): string {
  return env.XDG_CONFIG_HOME || (process.platform === "win32" && env.APPDATA)
    || join(homedir(), process.platform === "darwin" ? "Library/Application Support" : ".config");
}

/** World's own data folder. */
export function dataDirectory(env: Record<string, string | undefined>, platform: string = process.platform): string {
  const root = platform === "win32" ? env.LOCALAPPDATA || join(homedir(), "AppData/Local")
    : platform === "darwin" ? join(env.HOME || homedir(), "Library/Application Support")
    : env.XDG_DATA_HOME && isAbsolute(env.XDG_DATA_HOME) ? env.XDG_DATA_HOME : join(env.HOME || homedir(), ".local/share");
  return join(root, "ovis-world");
}

/** Omarchy's current theme files, or null where Omarchy cannot run. */
export function omarchyThemePaths(env: Record<string, string | undefined>, platform: string = process.platform,
): { state: string; config: string } | null {
  if (platform !== "linux") return null;
  const file = "omarchy/current/theme/colors.toml";
  return {
    state: join(env.XDG_STATE_HOME || join(homedir(), ".local/state"), file),
    config: join(configDirectory(env), file),
  };
}
