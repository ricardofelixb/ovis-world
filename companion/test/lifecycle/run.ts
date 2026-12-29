import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { deskRow, fakeDesk } from "../fake-hc/desk";
import { testProfile } from "../profile";

async function running(pid: number) {
  // A killed game's children can remain zombies until the system reaps them.
  const stat = await Bun.file(`/proc/${pid}/stat`).text().catch(() => "");
  return stat !== "" && !stat.includes(") Z ");
}

async function exercise(mode: "bye" | "kill") {
  const root = await mkdtemp(join(tmpdir(), "world-lifecycle-"));
  const core = await fakeDesk([deskRow("p1", "working")]);
  const game = Bun.spawn(["tools/godot.sh", "--headless", "--path", "game", "--script", "res://tests/lifecycle/run.gd", "--", mode], {
    env: { PATH: process.env.PATH, ...testProfile(root), HC_SOCKET: core.path }, stdout: "pipe",
  });
  const watchdog = setTimeout(() => game.kill("SIGKILL"), 14000);
  let first = 0, pid = 0, ready = -1, boundary = -1, start = 0;
  try {
    let buffer = "";
    for await (const chunk of game.stdout) {
      const lines = (buffer + new TextDecoder().decode(chunk)).split("\n");
      buffer = lines.pop()!;
      for (const line of lines) {
        if (line.startsWith("ready ")) {
          first = Number(line.slice(6));
          assert(await running(first));
          ready = core.calls.length;
          core.status("p1", "done");
        } else if (line.startsWith("rebuilt ")) {
          pid = Number(line.slice(8));
          assert(first > 0 && pid !== first && await running(pid));
          assert(!await running(first));
          boundary = core.calls.length;
          start = performance.now();
          if (mode === "kill") game.kill("SIGKILL");
        } else if (line.startsWith("IPC p95:")) console.log(line);
      }
    }
    const exit = await game.exited;
    assert(boundary >= 2 && (mode === "kill" ? game.signalCode === "SIGKILL" : exit === 0), "Lifecycle did not complete");
    const limit = mode === "kill" ? 6000 : 1500;
    while (await running(pid) && performance.now() - start < limit) await Bun.sleep(20);
    const elapsed = Math.round(performance.now() - start);
    assert(!await running(pid) && elapsed <= limit, "Companion outlived game");
    for (const calls of [core.calls.slice(0, ready), core.calls.slice(ready, boundary)]) {
      assert.equal(calls.filter(c => c.method === "events.subscribe").length, 1);
    }
    assert(!core.calls.some(c => c.method === "terminal.attach"));
    console.log(`Companion exited after ${mode} in ${elapsed} ms`);
  } finally {
    clearTimeout(watchdog);
    if (game.exitCode === null && !game.signalCode) game.kill("SIGKILL");
    await game.exited;
    await core.close();
    await rm(root, { recursive: true });
  }
}

await exercise("bye");
await exercise("kill");
