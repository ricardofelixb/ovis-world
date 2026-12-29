import { expect, test } from "bun:test";
import { hcTarget } from "../../src/platform/hc";

const linux = (env: NodeJS.ProcessEnv = {}, toml?: string, runtime = false) => ({
  env, platform: "linux" as const, home: "/home/test", uid: 123,
  exists: (path: string) => runtime && path === "/run/user/123", read: () => toml,
});
const socket = (path: string) => ({ kind: "socket", path } as const);

test("honors hc's socket, config, runtime and session state precedence", () => {
  expect(hcTarget(undefined, linux({ HC_SOCKET: "/explicit.sock" }, "bad toml"))).toEqual(socket("/explicit.sock"));
  const runtime = linux({ XDG_CONFIG_HOME: "/cfg", XDG_RUNTIME_DIR: "/rt", HC_SESSION: "scratch" });
  expect(hcTarget(undefined, { ...runtime, read(path) {
    expect(path).toBe("/cfg/herdr-core/config.toml");
    return 'socket = "/configured.sock"';
  } })).toEqual(socket("/configured.sock"));
  expect(hcTarget(undefined, runtime)).toEqual(socket("/rt/herdr-core/scratch.sock"));
  expect(hcTarget(undefined, linux({}, undefined, true))).toEqual(socket("/run/user/123/herdr-core/default.sock"));
  expect(hcTarget(undefined, linux({ XDG_STATE_HOME: "/state", HC_SESSION: "scratch" })))
    .toEqual(socket("/state/herdr-core/scratch/scratch.sock"));
  expect(hcTarget(undefined, linux())).toEqual(socket("/home/test/.local/state/herdr-core/default/default.sock"));
  expect(() => hcTarget(undefined, linux({}, "bad toml"))).toThrow();
});

test("uses hc's Windows pipe and honors XDG config overrides there", () => {
  const windows = { ...linux({ USERNAME: "A user-9_é", APPDATA: "C:\\App", LOCALAPPDATA: "C:\\Local", HC_SESSION: "scratch" }),
    platform: "win32" as const };
  expect(hcTarget(undefined, { ...windows, read(path) {
    expect(path).toBe("C:\\App\\herdr-core\\config.toml");
    return undefined;
  } })).toEqual(socket("\\\\.\\pipe\\herdr-core-Auser9-scratch.sock"));
  expect(hcTarget(undefined, { ...windows, env: { ...windows.env, XDG_CONFIG_HOME: "C:\\cfg" }, read(path) {
    expect(path).toBe("C:\\cfg\\herdr-core\\config.toml");
    return "socket = 'custom'";
  } })).toEqual(socket("custom"));
});

test("SSH takes precedence and accepts only a single host argument", () => {
  expect(hcTarget("me@rohan", linux({ HC_SOCKET: "/local" }))).toEqual({ kind: "ssh", host: "me@rohan",
    args: ["-T", "-o", "BatchMode=yes", "me@rohan", "hc", "connect"] });
  for (const invalid of ["", "-oProxyCommand=x", "two words", "host\n", "host\u007f", "host\u0085", 42, null]) {
    expect(() => hcTarget(invalid, linux({ HC_SOCKET: "/local" }))).toThrow("Invalid SSH host");
  }
});
