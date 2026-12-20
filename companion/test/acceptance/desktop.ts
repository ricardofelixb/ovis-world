import { mkdir, mkdtemp, rm, symlink } from "node:fs/promises";
import { tmpdir } from "node:os";
import { resolve } from "node:path";
import assert from "node:assert/strict";

export const root = resolve(import.meta.dir, "../../..");

// The game owns the actual companion. Keep both processes' outputs private until
// the caller has audited them, and never echo live game output on errors.
export async function desktop(mode: string, url: string | null, timeout: number,
  line: (text: string, pid: number, child: number, dir: string) => void,
  args: string[] = [], env: Record<string, string> = {}, audit?: (dir: string) => Promise<void>) {
  const dir = await mkdtemp(`${tmpdir()}/world-qa-`);
  try {
    if (url) await Bun.write(`${dir}/ovis-world/config.json`, JSON.stringify({ url, transcribe_via: "vps" }));
    if (mode === "scratch") {
      await mkdir(`${dir}/ovis-world`);
      const data = process.env.XDG_DATA_HOME || `${process.env.HOME}/.local/share`;
      await symlink(`${data}/ovis-world/local-stt`, `${dir}/ovis-world/local-stt`);
    }
    const childEnv = { ...process.env, ...env };
    const godot = [`${root}/tools/godot.sh`];
    const display: string[] = [];
    if (["bench", "soak", "scratch"].includes(mode) || env.SYNTHETIC_SHOTS) {
      if (process.platform === "linux") {
        const driver = childEnv.OVIS_DISPLAY_DRIVER || (childEnv.WAYLAND_DISPLAY ? "wayland" : "x11");
        display.push("--display-driver", driver);
        if (driver === "x11") display.push("--position", "5000,5000");
        if (driver === "wayland") godot.unshift(`${root}/tools/headless-wayland.sh`);
      }
      display.push("--resolution", "2x2", "--disable-vsync");
    } else {
      display.push("--headless");
    }
    const script = ["observe", "soak"].includes(mode) ? "desktop" : ["bench", "scratch"].includes(mode) ? mode : "scenario";
    const proc = Bun.spawn([...godot, "--path", `${root}/game`, ...display, "--audio-driver", "Dummy",
      "--script", `res://tests/acceptance/${script}.gd`, "--", mode, ...args], {
      env: { ...childEnv, TMPDIR: dir, XDG_DATA_HOME: dir, XDG_CACHE_HOME: dir,
        ...(url && { XDG_CONFIG_HOME: dir }), STOP_FILE: `${dir}/stop` }, stdout: "pipe", stderr: "pipe",
    });
    const timer = setTimeout(() => proc.kill(), timeout);
    const errors = Bun.write(`${dir}/stderr`, new Response(proc.stderr));
    let game = proc.pid, child = 0, complete = false;
    const log = Bun.file(`${dir}/stdout`).writer();
    try {
      let pending = "";
      for await (const chunk of proc.stdout) {
        if (url) log.write(chunk);
        pending += new TextDecoder().decode(chunk);
        const lines = pending.split("\n");
        pending = lines.pop()!;
        for (const text of lines) {
          if (text.startsWith("CHILD ")) {
            child = Number(text.slice(6));
            // The wrapper owns proc.pid. Soak needs the companion's parent for Godot RSS.
            if (mode === "soak" && process.platform === "linux") {
              const status = await Bun.file(`/proc/${child}/status`).text();
              game = Number(/^PPid:\s+(\d+)/m.exec(status)![1]);
            }
          }
          if (text === "CLOSING") complete = true;
          line(text, game, child, dir);
        }
      }
    } finally {
      if (!complete && proc.exitCode === null) proc.kill();
      await proc.exited;
      clearTimeout(timer);
      await log.end();
      await errors;
      const stderr = await Bun.file(`${dir}/stderr`).text();
      if (url && stderr && !audit) console.error(stderr);
      if (child) {
        for (let i = 0; i < 50 && await Bun.file(`/proc/${child}/status`).exists(); i++) await Bun.sleep(100);
        assert(!await Bun.file(`/proc/${child}/status`).exists(), "companion leaked");
      }
      await audit?.(dir);
      assert(!/ObjectDB .*leaked at exit/.test(stderr), "desktop leaked Godot objects");
      assert(!/ERROR:/.test(stderr), "desktop error");
    }
    assert(complete && child > 0 && proc.exitCode === 0, "desktop failed to finish");
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}
