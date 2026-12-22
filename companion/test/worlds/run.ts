import assert from "node:assert/strict";
import { mkdtempDisposable } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { startIpc } from "../../src/ipc/server";
import type { ServerMessage } from "../../src/ovis/protocol";
import { startFakeOvis } from "../fake-ovis";

const host = await startFakeOvis("night-shift");
const key = "conv:local:lunar";
const pane_id = "p2";
const focuses: (string | null)[] = [];
let observer: WebSocket;

// Keep a single fixture agent. Translate every focus request into an observe
// attach against fake Ovis, without deduplicating requests in the fixture.
const ipc = startIpc((send, signal) => {
  const agent = { key, paneId: pane_id, attention: "working" };
  let rev = 1;
  const snapshot = () => send({ type: "world.snapshot", rev, agents: { [key]: agent }, machines: {} });
  observer = new WebSocket(host.url.replace(/^http/, "ws") + "/ws");
  observer.onopen = () => observer.send(JSON.stringify({ type: "role", mode: "observe" }));
  observer.onmessage = event => {
    const frame: ServerMessage = JSON.parse(event.data);
    if (frame.type === "role-ack" && frame.mode === "observe") snapshot();
    if (frame.type === "pane-geometry") host.advance(100);
    if (frame.type === "pane-status" && frame.pane_id === pane_id) {
      agent.attention = String(frame.agent_status);
      send({ type: "world.patch", baseRev: rev, rev: ++rev,
        ops: [{ op: "put", collection: "agents", key, value: agent }] });
    }
  };
  signal.addEventListener("abort", () => observer.close(), { once: true });
  return snapshot;
}, agentKey => {
  focuses.push(agentKey);
  assert.equal(agentKey, key);
  observer.send(JSON.stringify({ type: "attach", pane_id, cols: 120, rows: 36, flow_control: "ack" }));
});

await using profile = await mkdtempDisposable(join(tmpdir(), "world-switch-"));
const dir = profile.path;
const game = Bun.spawn(["tools/godot.sh", "--headless", "--path", "game", "--script", "res://tests/worlds/run.gd"], {
  env: { ...process.env, XDG_DATA_HOME: dir, XDG_CONFIG_HOME: dir, HOME: dir, APPDATA: dir },
  stdin: Buffer.from(`${ipc.port} ${ipc.token}\n`), stdout: "pipe", stderr: "inherit", timeout: 8000,
});
try {
  let buffer = "";
  for await (const chunk of game.stdout) {
    const lines = (buffer + new TextDecoder().decode(chunk)).split("\n");
    buffer = lines.pop()!;
    for (const line of lines) {
      if (line === "switched") host.advance(599900);
      if (line.startsWith("welcomes=")) console.log(line);
    }
  }
  assert.equal(await game.exited, 0);
  assert.equal(await ipc.closed, "bye");
  assert.deepEqual(focuses, [key]);
  assert.deepEqual(host.log.frames.map(f => f.type), ["role", "attach"]);
  assert.deepEqual(host.log.frames[0], { type: "role", mode: "observe" });
  console.log("Fake host: one observe attach for", pane_id);
} finally {
  if (game.exitCode === null) game.kill();
  await game.exited;
  await host.close();
}
