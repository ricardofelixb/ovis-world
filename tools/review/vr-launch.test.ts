import { expect, test } from "bun:test";
import { chmodSync, copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { timeRoute } from "./vr-launch";

test("dry run prints only the isolated Mobile launch and route cues", () => {
  const result = Bun.spawnSync(["bash", "tools/vr-session.sh", "--dry-run", "--path", "vr-arrival", "--minutes", "10"], {
    env: { ...process.env, XR_RUNTIME_JSON: "/missing/private.json", OVIS_HEADLESS_WAYLAND: "0" },
  });
  expect(result.exitCode).toBe(0);
  expect(result.stdout.toString()).toContain("OVIS_HEADLESS_WAYLAND=required tools/headless-wayland.sh tools/godot.sh --display-driver wayland --path game --xr-mode on --rendering-method mobile -- --vr-path vr-arrival");
  expect(result.stdout.toString()).toContain("420s");
  expect(result.stdout.toString()).not.toContain("private.json");
});

test("real wrapper fails closed and bridges only the selected runtime and audio sockets", async () => {
  const dir = mkdtempSync(join(tmpdir(), "vr-launch-"));
  const host = join(dir, "host");
  const tools = join(dir, "tools");
  const bin = join(dir, "bin");
  const sockets = ["wivrn/comp_ipc", "pulse/native", "pipewire-0", "wayland-host"];
  const servers = sockets.map(() => createServer());
  try {
    for (const path of ["host/wivrn", "host/pulse", "tools/review", "bin"]) mkdirSync(join(dir, path), { recursive: true });
    for (const name of ["vr-session.sh", "headless-wayland.sh", "review/vr-launch.ts", "review/vr-evidence.ts"]) {
      copyFileSync(`tools/${name}`, join(tools, name));
      chmodSync(join(tools, name), 0o755);
    }
    symlinkSync(process.execPath, join(bin, "bun"));
    const git = Bun.which("git")!;
    symlinkSync(git, join(bin, "git"));
    for (const args of [["init", "-q"], ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "--allow-empty", "-qm", "base"]]) {
      expect(Bun.spawnSync([git, ...args], { cwd: dir }).exitCode).toBe(0);
    }
    for (const name of ["bash", "dirname", "env", "mktemp", "chmod", "cat", "rm", "sleep", "ln", "mkdir", "test"]) {
      symlinkSync(Bun.which(name)!, join(bin, name));
    }
    const manifest = join(dir, "runtime.json");
    const marker = join(dir, "godot-called");
    const env = { HOME: dir, PATH: bin, XDG_RUNTIME_DIR: host, XR_RUNTIME_JSON: manifest,
      WAYLAND_DISPLAY: "wayland-host", WAYLAND_SOCKET: "7", DISPLAY: ":5", SWAYSOCK: "desktop", MARKER: marker };
    async function launch(...args: string[]) {
      const process = Bun.spawn(["bash", "tools/vr-session.sh", "--path", "vr-desk", ...args], { cwd: dir, env, stdout: "pipe", stderr: "pipe" });
      return Promise.all([process.exited, new Response(process.stdout).text(), new Response(process.stderr).text()]);
    }
    const noRuntime = await launch();
    expect(noRuntime[0]).not.toBe(0);
    expect(noRuntime[2]).toContain("runtime");
    writeFileSync(join(dir, "libopenxr_wivrn.so"), "fixture");
    writeFileSync(manifest, JSON.stringify({ file_format_version: "1.0.0", runtime: { library_path: "./libopenxr_wivrn.so" } }));
    await Promise.all(servers.map((server, i) => new Promise<void>(resolve => server.listen(join(host, sockets[i]), resolve))));
    const notIsolated = await launch();
    expect(notIsolated[0]).not.toBe(0);
    expect(notIsolated[2]).toContain("sway");
    expect(await Bun.file(marker).exists()).toBe(false);
    writeFileSync(join(bin, "sway"), `#!${process.execPath}\nimport {createServer} from 'node:net';\ncreateServer().listen(process.env.XDG_RUNTIME_DIR+'/wayland-test');\n`, { mode: 0o755 });
    writeFileSync(join(tools, "godot.sh"), `#!/usr/bin/env bash
set -eu
[[ ! \${DISPLAY+x} && ! \${WAYLAND_SOCKET+x} && ! \${SWAYSOCK+x} ]]
[[ $WAYLAND_DISPLAY == wayland-test && $XDG_RUNTIME_DIR != '${host}' ]]
[[ -S $XDG_RUNTIME_DIR/wivrn/comp_ipc && -S $XDG_RUNTIME_DIR/pulse/native && -S $XDG_RUNTIME_DIR/pipewire-0 ]]
[[ ! -e $XDG_RUNTIME_DIR/wayland-host && $XR_RUNTIME_JSON == '${manifest}' ]]
[[ $* == '--display-driver wayland --path game --xr-mode on --rendering-method mobile -- --vr-path vr-desk' ]]
printf called > "$MARKER"
printf 'private terminal text\\nOVIS_VR_ROUTE ready\\n'
`, { mode: 0o755 });
    await new Promise<void>(resolve => servers[1].close(() => resolve()));
    const noPulse = await launch();
    expect(noPulse[0]).not.toBe(0);
    expect(noPulse[2]).toContain("PulseAudio");
    expect(await Bun.file(marker).exists()).toBe(false);
    await new Promise<void>(resolve => servers[1].listen(join(host, sockets[1]), resolve));
    const ok = await launch("--output", "desk-test");
    expect(ok[0]).toBe(0);
    expect(readFileSync(marker, "utf8")).toBe("called");
    expect(ok.join()).not.toContain("private terminal text");
    expect(readFileSync(join(dir, "review/out/vr/desk-test/run.json"), "utf8")).not.toContain(host);
  } finally {
    for (const server of servers) if (server.listening) server.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test("arrival cues start after readiness and completion stops a still-running stub", async () => {
  const child = Bun.spawn([process.execPath, "-e", 'console.log("OVIS_VR_ROUTE ready"); setInterval(() => {}, 1000)'], { stdout: "pipe" });
  const cues: number[] = [];
  const route = await timeRoute(child, 100, (_phase, elapsed) => cues.push(elapsed));
  expect(route.status).toBe("complete");
  expect(route.elapsedMs).toBeGreaterThanOrEqual(100);
  expect(cues).toHaveLength(4);
  expect(cues[0]).toBe(0);
});

test("loss or an early exit cannot complete an arrival route", async () => {
  for (const event of ["", "OVIS_VR_ROUTE interrupted"]) {
    const child = Bun.spawn([process.execPath, "-e", `console.log("OVIS_VR_ROUTE ready\\n${event}")`], { stdout: "pipe" });
    expect((await timeRoute(child, 100, () => {})).status).toBe("interrupted");
  }
});
