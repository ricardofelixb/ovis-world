import assert from "node:assert/strict";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import { dataDirectory } from "../src/platform/config";

/** Keeps a launched game or companion out of the player's folders, including the installed voice. */
export function testProfile(root: string) {
  const HC_SOCKET = process.platform === "win32" ? `\\\\.\\pipe\\world-test-${randomUUID()}` : join(root, "missing-hc.sock");
  const env = { HOME: root, XDG_CONFIG_HOME: root, XDG_DATA_HOME: root, APPDATA: root, LOCALAPPDATA: root, HC_SOCKET };
  for (const platform of ["linux", "darwin", "win32"]) {
    assert(dataDirectory(env, platform).startsWith(join(root, "/")), `The ${platform} data folder is not in ${root}`);
  }
  return env;
}
