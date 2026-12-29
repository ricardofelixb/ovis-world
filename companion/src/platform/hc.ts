import { existsSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { posix, win32 } from "node:path";
import type { HcTarget } from "../hc/client";

function readConfig(path: string) {
  try { return readFileSync(path, "utf8"); }
  catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
  }
}

export function hcTarget(ssh: unknown, {
  env = process.env, platform = process.platform, home = homedir(), uid = process.getuid?.(),
  exists = (path: string) => existsSync(path), read = readConfig,
} = {}): HcTarget {
  if (ssh !== undefined) {
    if (typeof ssh !== "string" || !ssh || ssh.startsWith("-") || /[\s\p{Cc}]/u.test(ssh)) {
      throw new Error("Invalid SSH host");
    }
    return { kind: "ssh", host: ssh, args: ["-T", "-o", "BatchMode=yes", ssh, "hc", "connect"] };
  }
  const socket = (path: string): HcTarget => ({ kind: "socket", path });
  if (env.HC_SOCKET) return socket(env.HC_SOCKET);
  const windows = platform === "win32";
  const { join } = windows ? win32 : posix;
  const config = env.XDG_CONFIG_HOME || (windows ? env.APPDATA || join(home, "AppData", "Roaming") : join(home, ".config"));
  const text = read(join(config, "herdr-core", "config.toml"));
  if (text !== undefined) {
    const { socket: path } = Bun.TOML.parse(text) as { socket?: unknown };
    if (path !== undefined) {
      if (typeof path !== "string" || !path) throw new Error("Invalid hc socket");
      return socket(path);
    }
  }
  const session = env.HC_SESSION || "default";
  if (windows) {
    const account = (env.USERNAME || "").replace(/[^a-zA-Z0-9]/g, "");
    return socket(`\\\\.\\pipe\\herdr-core-${account}-${session}.sock`);
  }
  const userRuntime = `/run/user/${uid}`;
  const runtime = env.XDG_RUNTIME_DIR || (uid !== undefined && exists(userRuntime) ? userRuntime : undefined);
  if (runtime) return socket(join(runtime, "herdr-core", `${session}.sock`));
  const state = env.XDG_STATE_HOME || join(home, ".local", "state");
  return socket(join(state, "herdr-core", session, `${session}.sock`));
}
