import { homedir } from "node:os";
import { join } from "node:path";

export function configDirectory(env: Record<string, string | undefined>): string {
  return env.XDG_CONFIG_HOME || (process.platform === "win32" && env.APPDATA)
    || join(homedir(), process.platform === "darwin" ? "Library/Application Support" : ".config");
}
