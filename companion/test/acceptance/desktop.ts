import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { resolve } from "node:path";
import assert from "node:assert/strict";
import { testProfile } from "../profile";

export const root = resolve(import.meta.dir, "../../..");

// The game owns the actual companion. Keep both processes' outputs private until
// the caller has audited them, and never echo live game output on errors.
export async function desktop(mode: string, socket: string | null, timeout: number,
  line: (text: string, pid: number, child: number, dir: string) => void,
  args: string[] = [], env: Record<string, string> = {}, audit?: (dir: string) => Promise<void>,
  setup?: (dir: string) => Promise<unknown>) {
  const dir = await mkdtemp(`${tmpdir()}/world-qa-`);
  try {
    await setup?.(dir);
    const rendered = ["bench", "soak", "scratch"].includes(mode) || env.SYNTHETIC_SHOTS;
    const godot = rendered ? `${root}/tools/render-godot.sh` : `${root}/tools/godot.sh`;
    const display = rendered ? ["--resolution", "2x2", "--disable-vsync"] : ["--headless"];
    const script = ["observe", "soak"].includes(mode) ? "desktop" : ["bench", "scratch"].includes(mode) ? mode : "scenario";
    const proc = Bun.spawn([godot, "--path", `${root}/game`, ...display, "--audio-driver", "Dummy",
      "--script", `res://tests/acceptance/${script}.gd`, "--", mode, ...args], {
      env: { ...process.env, TMPDIR: dir, XDG_CACHE_HOME: dir, ...testProfile(dir),
        ...(socket !== null && { HC_SOCKET: socket }), ...env, STOP_FILE: `${dir}/stop` }, stdout: "pipe", stderr: "pipe",
    });
    const timer = setTimeout(() => proc.kill(), timeout);
    const errors = Bun.write(`${dir}/stderr`, new Response(proc.stderr));
    let game = proc.pid, child = 0, complete = false;
    const log = Bun.file(`${dir}/stdout`).writer();
    try {
      let pending = "";
      for await (const chunk of proc.stdout) {
        if (socket) log.write(chunk);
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
      if (socket && stderr && !audit) console.error(stderr);
      if (child) {
        for (let i = 0; i < 50 && await Bun.file(`/proc/${child}/status`).exists(); i++) await Bun.sleep(100);
        assert(!await Bun.file(`/proc/${child}/status`).exists(), "companion leaked");
      }
      await audit?.(dir);
      assert(!/ObjectDB .*leaked at exit/.test(stderr), "desktop leaked Godot objects");
      assert(!/ERROR:/.test(stderr), "desktop error");
    }
    if (!complete && socket && !audit) console.error(await Bun.file(`${dir}/stdout`).text());
    assert(complete && child > 0 && proc.exitCode === 0, "desktop failed to finish");
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}
