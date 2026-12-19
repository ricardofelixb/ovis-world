import { homedir } from "node:os";
import { join } from "node:path";

export function configDirectory(env: Record<string, string | undefined>): string {
  return env.XDG_CONFIG_HOME || (process.platform === "win32" && env.APPDATA)
    || join(homedir(), process.platform === "darwin" ? "Library/Application Support" : ".config");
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
