import assert from "node:assert/strict";
import { mkdtempDisposable } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fakeHc, rpc } from "../fake-hc";
import { startFakeOvis } from "../fake-ovis";
import { loadScenario } from "../fake-ovis/scenario";
import { testProfile } from "../profile";

async function play(name: string, env: NodeJS.ProcessEnv, advance: (line: string) => void) {
  const side = Bun.spawn(["bun", "companion/src/main.ts"], { env, stdout: "pipe", stderr: "inherit", timeout: 16000 });
  const { value } = await side.stdout.getReader().read();
  const boot = new TextDecoder().decode(value).trim().split(" ").slice(-2).join(" ");
  const game = Bun.spawn(["tools/godot.sh", "--headless", "--path", "game", "--script", "res://tests/presentation/run.gd"], {
    env, stdin: Buffer.from(`${boot} ${name}\n`), stdout: "pipe", stderr: "pipe", timeout: 12000,
  });
  const errors = new Response(game.stderr).text();
  try {
    let pending = "";
    for await (const chunk of game.stdout.pipeThrough(new TextDecoderStream())) {
      const lines = (pending + chunk).split("\n");
      pending = lines.pop()!;
      for (const line of lines) advance(line.trim());
    }
    assert.doesNotMatch(await errors, /ERROR:/);
    assert.equal(await game.exited, 0, `${name} did not finish`);
    assert.equal(await side.exited, 0);
  } finally {
    game.kill(); side.kill();
    await Promise.all([game.exited, side.exited]);
  }
}

{
  await using dir = await mkdtempDisposable(join(tmpdir(), "world-desk-"));
  const { HC_SOCKET } = testProfile(dir.path);
  const lead = { address: "t3", state: "live", created_ms: 100, argv: ["pi"], cwd: "/lab", turn: 1 };
  let screen = "● The clock is set.\nDo not show ghp_screen_fixture\n─────";
  const host = await fakeHc({ path: HC_SOCKET, machines: [{ name: "remote", state: "connected" }], terminals: [
    { ...lead, status: { state: "working", title: "Checking the clock" } },
    { ...lead, address: "remote/t3", status: { state: "done" } },
  ], onCall({ method, params, id }, peer) {
    if (method !== "terminal.read") return;
    const { terminal, lines } = params as { terminal: string; lines: number };
    assert.equal(lines, 0);
    assert.ok(["t3", "remote/t3"].includes(terminal));
    peer.write(rpc(id, { text: terminal === "t3" ? screen : "", how: "screen", complete: true }));
    return true;
  } });
  let seq = 0;
  const event = (type: string, data: object) => host.notify({ jsonrpc: "2.0", method: "event", params: { seq: ++seq, terminal: "t3", type, data } });
  const status = (state: string, msg?: string) => event("status", { status: { state, msg } });
  const stages: string[] = [];
  try {
    await play("hc-preview", { ...process.env, ...testProfile(dir.path), HC_SOCKET }, line => {
      if (!line.startsWith("hc:")) return;
      stages.push(line);
      switch (line) {
        case "hc:finish-status": status("done"); break;
        case "hc:finish-turn": event("turn", { turn: 2 }); break;
        case "hc:replace-labels": event("labels", { labels: { "agent.model": "Label changed" } }); break;
        case "hc:next-finish":
          screen = "╭─────╮\n│ >   │\n╰─────╯";
          status("working"); status("done", "The fallback is clean.\nDo not show ghp_status_fixture");
          event("turn", { turn: 3 }); break;
        case "hc:seen-by-herdr":
          status("working"); event("labels", { labels: { "herdr.seen": "4" } });
          status("done"); event("turn", { turn: 4 }); break;
      }
    });
    assert.deepEqual(stages, ["hc:finish-status", "hc:finish-turn", "hc:replace-labels", "hc:next-finish", "hc:seen-by-herdr", "hc:verified"]);
    assert.ok(host.calls.some(c => c.method === "terminal.read" && (c.params as { terminal: string }).terminal === "t3"));
    assert.ok(host.calls.every(c => ["hello", "machine.list", "events.subscribe", "doc.get", "terminal.read"].includes(c.method)));
    console.log("hc-preview: finished replies, local seen and Herdr seen; no writes or attaches");
  } catch (error) {
    console.error("hc-preview stages completed:", stages.join(", ") || "none");
    throw error;
  } finally { await host.close(); }
}

for (const name of ["reconnect", "helpers"]) {
  const scenario = await loadScenario(name === "helpers" ? "night-shift" : name);
  const first = scenario.steps[0]!;
  if (name === "helpers" && "roster" in first) {
    first.roster[1]!.parent_pane_id = "p1";
    scenario.steps[1] = { at_ms: 100, roster: first.roster.slice(0, 1) };
  }
  await using dir = await mkdtempDisposable(join(tmpdir(), "world-desk-"));
  const host = await startFakeOvis(scenario);
  try {
    await Bun.write(join(dir.path, "ovis-world/config.json"), JSON.stringify({ url: host.url }));
    await play(name, { ...process.env, ...testProfile(dir.path) }, line => { if (line === "advance") host.advance(150); });
    assert.equal(host.log.seen.length, 0);
    assert.ok(host.log.frames.every(f => f.type !== "attach"));
    console.log(`${name}: no seen requests or unfocused attaches`);
  } finally { await host.close(); }
}
