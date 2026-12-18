import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { emptyWorld, reduce } from "../../src/model";
import { discover } from "../../src/ovis/discovery";
import { startFakeOvis } from "../fake-ovis";

test("a roster change retains helper links, finish epoch and the hub status clock", async () => {
  const host = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ pane: "a", conversation: "orbit", status: "idle" }] },
    { at_ms: 1, roster: [{ pane: "a", conversation: "orbit", status: "done", finish_id: 7, changed_at: 1234 },
      { pane: "b", conversation: "lunar", status: "working", parent_pane_id: "a" }] },
  ] });
  const root = await mkdtemp(join(tmpdir(), "world-test-"));
  const owner = new AbortController();
  try {
    await Bun.write(join(root, "ovis-world/config.json"), JSON.stringify({ url: host.url }));
    let world = emptyWorld();
    await discover(AbortSignal.any([owner.signal, AbortSignal.timeout(2000)]), event => {
      world = reduce(world, event).model;
      const count = Object.keys(world.agents).length;
      if (count === 1) host.advance(1);
      if (count === 2) owner.abort();
    }, () => {}, { XDG_CONFIG_HOME: root });
    expect(world.agents["conv:local:orbit"]).toMatchObject({ finish: { id: 7, epoch: "shift" },
      helpers: ["conv:local:lunar"], changedAt: 1234 });
  } finally {
    await host.close();
    await rm(root, { recursive: true });
  }
});

test("an already presented finish never flashes as new on startup", async () => {
  const host = await startFakeOvis("night-shift", {
    finishes: [{ pc: "local", pane: "p3", epoch: "shift", id: 1 }],
  });
  const owner = new AbortController();
  try {
    let world = emptyWorld();
    const states: string[] = [];
    await discover(AbortSignal.any([owner.signal, AbortSignal.timeout(2000)]), event => {
      world = reduce(world, event).model;
      const agent = world.agents["conv:local:solar"];
      if (agent) {
        states.push(agent.attention);
        owner.abort();
      }
    }, () => {}, undefined, { url: host.url });
    expect(states).toEqual(["idle"]);
    expect(host.log.seen).toEqual([]);
  } finally {
    await host.close();
  }
});

test("configured SDK discovery observes the roster and rebuilds after an event socket drop", async () => {
  const host = await startFakeOvis("reconnect", { requireToken: true });
  const root = await mkdtemp(join(tmpdir(), "world-test-"));
  const owner = new AbortController();
  try {
    await Bun.write(join(root, "ovis-world/config.json"), JSON.stringify({ url: host.url, token_env: "OVIS_TOKEN" }));
    let world = emptyWorld();
    const transitions: string[] = [];
    const watching = discover(owner.signal, event => {
      world = reduce(world, event).model;
      const state = world.agents["conv:local:orbit"]?.freshness ?? "missing";
      if (transitions.at(-1) !== state) transitions.push(state);
    }, () => {},
      { XDG_CONFIG_HOME: root, OVIS_TOKEN: host.token });
    const agent = () => world.agents["conv:local:orbit"];
    async function waitFor(value: "working" | "stale" | "done") {
      const field = value === "stale" ? "freshness" : "attention";
      for (let i = 0; i < 200 && agent()?.[field] !== value; i++) await Bun.sleep(10);
      expect(agent()?.[field]).toBe(value);
    }
    await waitFor("working");
    host.advance(150);
    await waitFor("stale");
    await waitFor("done");
    owner.abort();
    await watching;
    expect(transitions.slice(transitions.indexOf("live"))).toEqual(["live", "stale", "live"]);
    expect(host.log.requests).toContain("GET /api/machines");
    expect(host.log.requests.every(path => path.startsWith("GET "))).toBe(true);
    expect(host.log.frames.map(f => f.type === "role" && f.mode)).toEqual(["observe", "observe"]);
  } finally {
    owner.abort();
    await host.close();
    await rm(root, { recursive: true });
  }
});
