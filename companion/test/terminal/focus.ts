import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { startFakeOvis } from "../fake-ovis";
import { testProfile } from "../profile";

const root = await mkdtemp(join(tmpdir(), "world-focus-"));
const binary = join(root, "companion");
const row = (pane: string, conversation: string) => ({ pane, conversation, status: "working" as const });
const other = row("p3", "nova");
const host = await startFakeOvis({ runtime: "hc", steps: [
  { at_ms: 0, roster: [row("p1", "orbit"), other] },
  { at_ms: 1, roster: [row("p2", "orbit"), other] },
  { at_ms: 2, roster: [row("p2", "lunar"), other] },
] }, { requireToken: true, geometry: { cols: 200, rows: 120 } });
try {
  const build = Bun.spawn(["bun", "build", "src/main.ts", "--compile", "--env=disable", "--no-compile-autoload-dotenv",
    "--no-compile-autoload-bunfig", "--outfile", binary], { cwd: "companion" });
  assert.equal(await build.exited, 0);
  await Bun.write(join(root, "ovis-world/config.json"), JSON.stringify({ url: host.url, token_env: "OVIS_TOKEN" }));
  const child = Bun.spawn([binary], { cwd: root, env: { ...testProfile(root), OVIS_TOKEN: host.token }, stdout: "pipe" });
  try {
    const { value } = await child.stdout.getReader().read();
    const [, , port, token] = new TextDecoder().decode(value).trim().split(" ");
    const ws = new WebSocket(`ws://127.0.0.1:${port}`);
    const send = (msg: object) => ws.send(JSON.stringify({ v: 1, ...msg }));
    ws.onopen = () => send({ type: "hello", protocol: "ovis-world-ipc", major: 1, minor: 0, game_version: "dev", token });
    const focus = (key: string | null) => send({ type: "focus.set", agent_key: key && `conv:local:${key}` });
    const events: string[] = [];
    let input_id = "";
    ws.onmessage = ({ data }) => {
      const frame = JSON.parse(data);
      if (frame.type === "world.snapshot" && frame.agents["conv:local:orbit"]?.paneId === "p1") events.push("roster");
      if (frame.type === "heartbeat") send({ type: "heartbeat" });
      if (frame.type === "desk.terminal.status" && frame.message) events.push(frame.message);
      if (frame.type === "terminal.state") {
        input_id = frame.input_id;
        events.push(frame.ready ? "ready" : "inactive");
      }
      if (frame.type === "desk.terminal.grid" && frame.cols === 200 && frame.rows === 120 &&
          Array.isArray(frame.runs) && frame.runs[0]?.[0]?.[0] === 0 &&
          String(frame.runs[0]?.[0]?.[1] ?? "").startsWith("Observatory")) {
        events.push(frame.agent_key);
      }
    };
    async function wait(event: string, timeout = 1000) {
      const end = performance.now() + timeout;
      while (!events.includes(event) && performance.now() < end) await Bun.sleep(5);
      assert(events.includes(event), `missing ${event}`);
      events.splice(0, events.indexOf(event) + 1);
    }
    await wait("roster", 2000);
    focus("orbit");
    await wait("conv:local:orbit");
    host.advance(1);
    await wait("Session changed");
    await wait("conv:local:orbit");
    host.advance(1);
    await wait("Session changed");
    await wait("conv:local:lunar");
    focus("nova");
    await wait("conv:local:nova");
    focus(null);
    await Bun.sleep(150);
    host.emit({ type: "pty-data", pane_id: "p3", data: "after blur" });
    await Bun.sleep(50);
    // Detached watches follow the roster independently of terminal focus.
    const watches = host.log.frames.filter(f => f.type === "conversation-watch");
    const watch = (pane_id: string, enabled: boolean) => ({ type: "conversation-watch", pane_id, enabled, detached: true });
    assert.deepEqual(watches, [watch("p1", true), watch("p3", true), watch("p1", false), watch("p2", true)]);
    const timeline = host.log.frames.map(f => {
      if (f.type === "conversation-watch") return;
      if (f.type === "role") { assert.equal(f.mode, "observe"); return; }
      if (f.type === "attach") assert(f.flow_control === "ack" && !("keep_size" in f));
      assert(["attach", "detach", "pty-ack"].includes(f.type) && "pane_id" in f);
      return `${f.type}:${f.pane_id}`;
    }).filter(Boolean);
    assert.deepEqual(timeline, ["p1", "p2", "p2", "p3"].flatMap(p => [`attach:${p}`, `pty-ack:${p}`, `detach:${p}`]));
    console.log("Compiled companion, hc, 200x120:", timeline.join(" "));
    const agent_key = "conv:local:nova";
    focus("nova");
    send({ type: "terminal.begin", agent_key });
    await wait("ready");
    assert(input_id);
    const key = { type: "terminal.key", agent_key, input_id, key: "Enter", text: "", shift: false, ctrl: false, alt: false };
    send({ ...key, shift: 1 });
    send({ ...key, text: "\r" });
    send({ ...key, agent_key: "conv:local:lunar" });
    send({ ...key, input_id: "stale" });
    send({ ...key, key: "", text: "hello" });
    send({ ...key, shift: true });
    send(key);
    send({ type: "terminal.end", agent_key });
    await wait("inactive");
    assert.equal(input_id, "");
    send(key);
    focus(null);
    await Bun.sleep(100);
    assert.deepEqual(host.log.frames.filter(f => f.type === "input").map(f => f.text), ["hello", "\x1b\r", "\r"]);
    assert.equal(host.log.frames.at(-1)?.type, "detach");
    console.log("Compiled companion: native typing, newline, submit and release");
    send({ type: "bye" });
    assert.equal(await child.exited, 0);
  } finally {
    if (child.exitCode === null) child.kill();
    await child.exited;
  }
} finally {
  await host.close();
  await rm(root, { recursive: true });
}
