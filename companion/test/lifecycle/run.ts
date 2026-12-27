import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { startFakeOvis } from "../fake-ovis";
import { testProfile } from "../profile";

async function running(pid: number) {
  // A killed game's children can remain zombies until the system reaps them.
  const stat = await Bun.file(`/proc/${pid}/stat`).text().catch(() => "");
  return stat !== "" && !stat.includes(") Z ");
}

async function exercise(mode: "bye" | "kill") {
  const root = await mkdtemp(join(tmpdir(), "world-lifecycle-"));
  const host = await startFakeOvis("night-shift", { requireToken: true });
  await Bun.write(join(root, "ovis-world/config.json"), JSON.stringify({ url: host.url, token_env: "OVIS_TOKEN" }));
  const game = Bun.spawn(["tools/godot.sh", "--headless", "--path", "game", "--script", "res://tests/lifecycle/run.gd", "--", mode], {
    env: { PATH: process.env.PATH, ...testProfile(root), OVIS_TOKEN: host.token }, stdout: "pipe",
  });
  const watchdog = setTimeout(() => game.kill("SIGKILL"), 14000);
  let first = 0, pid = 0, ready = -1, boundary = -1, requests = -1, start = 0;
  try {
    let buffer = "";
    for await (const chunk of game.stdout) {
      const lines = (buffer + new TextDecoder().decode(chunk)).split("\n");
      buffer = lines.pop()!;
      for (const line of lines) {
        if (line.startsWith("ready ")) {
          first = Number(line.slice(6));
          assert(await running(first));
          ready = host.log.frames.length;
          host.advance(100);
        } else if (line.startsWith("rebuilt ")) {
          pid = Number(line.slice(8));
          assert(first > 0 && pid !== first && await running(pid));
          assert(!await running(first));
          boundary = host.log.frames.length;
          requests = host.log.requests.length;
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
    assert.equal(host.log.requests.length, requests, "Unexpected request after rebuild");
    assert(host.log.requests.every(path => path.startsWith("GET ")));
    const panes = ["p1", "p2", "p3"]; // night-shift keeps the same leads across the restart.
    for (const frames of [host.log.frames.slice(0, ready), host.log.frames.slice(ready, boundary)]) {
      assert(frames.some(f => f.type === "role"), "Both launches must negotiate observe");
      for (const frame of frames) {
        if (frame.type === "role") assert.deepEqual(frame, { type: "role", mode: "observe" });
        else {
          assert(frame.type === "conversation-watch" && panes.includes(frame.pane_id));
          assert.deepEqual(frame, { type: "conversation-watch", pane_id: frame.pane_id, enabled: true, detached: true });
        }
      }
    }
    const tail = host.log.frames.slice(boundary);
    for (const frame of tail) {
      assert(frame.type === "detach" && panes.includes(frame.pane_id));
      assert.deepEqual(frame, { type: "detach", pane_id: frame.pane_id });
    }
    console.log(`Fake host after ${mode}: frames=${JSON.stringify(tail.map(f => f.type))}, companion exited in ${elapsed} ms`);
  } finally {
    clearTimeout(watchdog);
    if (game.exitCode === null && !game.signalCode) game.kill("SIGKILL");
    await game.exited;
    await host.close();
    await rm(root, { recursive: true });
  }
}

await exercise("bye");
await exercise("kill");
