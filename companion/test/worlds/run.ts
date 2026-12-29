import assert from "node:assert/strict";
import { mkdtempDisposable } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { deskRow, fakeDesk } from "../fake-hc/desk";
import { testProfile } from "../profile";

const core = await fakeDesk([deskRow("p1", "working")]);

await using profile = await mkdtempDisposable(join(tmpdir(), "world-switch-"));
const dir = profile.path;
const game = Bun.spawn(["tools/godot.sh", "--headless", "--path", "game", "--script", "res://tests/worlds/run.gd"], {
  env: { ...process.env, ...testProfile(dir), HC_SOCKET: core.path },
  stdout: "pipe", stderr: "inherit", timeout: 12000,
});
try {
  let buffer = "";
  for await (const chunk of game.stdout) {
    const lines = (buffer + new TextDecoder().decode(chunk)).split("\n");
    buffer = lines.pop()!;
    for (const line of lines) {
      if (line === "attached") core.status("p1", "done");
      if (line === "switched") core.status("p1", "working");
      if (line.startsWith("welcomes=")) console.log(line);
    }
  }
  assert.equal(await game.exited, 0);
  const attaches = core.calls.filter(c => c.method === "terminal.attach");
  assert.equal(attaches.length, 1);
  const attach = attaches[0]!.params as { terminal: string; observe: boolean };
  assert.equal(attach.terminal, "p1");
  assert.equal(attach.observe, true);
  assert.equal(core.writes.length, 0);
} finally {
  if (game.exitCode === null) game.kill();
  await game.exited;
  await core.close();
}
