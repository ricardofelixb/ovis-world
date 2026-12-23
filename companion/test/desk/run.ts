import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { startFakeOvis } from "../fake-ovis";
import { loadScenario } from "../fake-ovis/scenario";
import { testProfile } from "../profile";

const finish = { pc: "local", pane: "p3", epoch: "shift", id: 1 };
for (const name of ["night-shift", "reconnect", "helpers"]) {
  const scenario = await loadScenario(name === "helpers" ? "night-shift" : name);
  const first = scenario.steps[0]!;
  if (name === "helpers" && "roster" in first) {
    first.roster[1]!.parent_pane_id = "p1";
    scenario.steps[1] = { at_ms: 100, roster: first.roster.slice(0, 1) };
  }
  if (name === "night-shift") {
    first && "roster" in first && (first.roster[2]!.changed_at = Date.now());
    scenario.steps.push({ at_ms: 600001, emit: { type: "machine-event", event: { type: "seen", finishes: [finish] } } });
  }
  const host = await startFakeOvis(scenario);
  const dir = await mkdtemp(join(tmpdir(), "world-desk-"));
  const env = { ...process.env, ...testProfile(dir) };
  await Bun.write(join(dir, "ovis-world/config.json"), JSON.stringify({ url: host.url }));
  const side = Bun.spawn(["bun", "companion/src/main.ts"], { env, stdout: "pipe", stderr: "inherit", timeout: 12000 });
  const { value } = await side.stdout.getReader().read();
  const boot = new TextDecoder().decode(value).trim().split(" ").slice(-2).join(" ");
  const game = Bun.spawn(["tools/godot.sh", "--headless", "--path", "game", "--script", "res://tests/presentation/run.gd"], {
    env, stdin: Buffer.from(`${boot} ${name}\n`), stdout: "pipe", stderr: "pipe", timeout: 9000,
  });
  const errors = new Response(game.stderr).text();
  try {
    for await (const chunk of game.stdout) {
      const line = new TextDecoder().decode(chunk).trim();
      if (line.endsWith("called")) assert.equal(host.log.seen.length, 0);
      if (line.endsWith("advance")) host.advance(150);
      if (line.endsWith("other-client")) {
        assert.deepEqual(host.log.seen, [{ ...finish, presented: "new" }]);
        host.advance(600001);
      }
    }
    assert.doesNotMatch(await errors, /ERROR:/);
    assert.equal(await game.exited, 0, name);
    assert.equal(await side.exited, 0);
    assert.equal(host.log.seen.length, name === "night-shift" ? 1 : 0);
    assert.ok(host.log.frames.every(f => f.type !== "attach" || (name === "night-shift" && f.pane_id === "p3")));
    console.log(`${name}: ${host.log.seen.length} seen requests, no unfocused attaches`);
  } finally {
    game.kill(); side.kill();
    await Promise.all([game.exited, side.exited, host.close()]);
    await rm(dir, { recursive: true, force: true });
  }
}
