import { expect, test } from "bun:test";
import { setTimeout as delay } from "node:timers/promises";
import { emptyWorld, reduce } from "../../src/model";
import { deskActivity } from "../../src/ovis/activity";
import { discover } from "../../src/ovis/discovery";
import { startFakeOvis } from "../fake-ovis";

async function fixture(detached = true) {
  const roster = ["a", "b", "c", "helper"].map(pane => ({ pane, conversation: pane, status: "working" as const,
    ...(pane === "helper" && { parent_pane_id: "a" }) }));
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] }, { detachedWatch: detached });
  const config = { url: host.url };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(AbortSignal.any([initial.signal, AbortSignal.timeout(1500)]), event => {
    world = reduce(world, event).model;
    initial.abort();
  }, () => {}, undefined, config);
  const owner = new AbortController();
  const frames: unknown[] = [];
  const sync = deskActivity(config, frame => frames.push(frame), owner.signal, () => f.world);
  const f = { host, frames, owner, world, sync,
    watched: () => host.log.frames.filter(m => m.type === "conversation-watch"),
    async close() { owner.abort(); await host.close(); } };
  return f;
}

async function until(done: () => boolean) {
  for (let i = 0; i < 100 && !done(); i++) await delay(10);
  expect(done()).toBeTrue();
}

test("each eligible lead gets a detached watch and only its key comes back", async () => {
  const f = await fixture();
  try {
    f.sync();
    await until(() => f.watched().length === 3);
    expect(f.watched().map(m => "pane_id" in m && m.pane_id).sort()).toEqual(["a", "b", "c"]);
    expect(f.watched().every(m => "detached" in m && m.detached && m.enabled)).toBeTrue();
    expect(f.host.log.frames.some(m => m.type === "attach" || m.type === "watch")).toBeFalse();
    const requests = f.host.log.requests.length;
    // Activity during a read and streaming bursts collapse to one hint per lead.
    for (let i = 0; i < 5; i++) f.host.emit({ type: "conversation-delta", pane_id: "b", delta: "private words" });
    f.host.emit({ type: "conversation-changed", pane_id: "a", signature: "private" });
    f.host.emit({ type: "conversation-changed", pane_id: "helper", signature: "x" });
    await until(() => f.frames.length === 2);
    await delay(600);
    expect(f.frames.sort((x, y) => JSON.stringify(x).localeCompare(JSON.stringify(y)))).toEqual([
      { type: "desk.preview.changed", agent_key: "conv:local:a" },
      { type: "desk.preview.changed", agent_key: "conv:local:b" }]);
    // Idle quiet: no polling, HTTP reads or repeat hints while nothing happens.
    f.frames.length = 0;
    const sent = f.host.log.frames.length;
    f.sync();
    await delay(1200);
    expect(f.frames).toEqual([]);
    expect(f.host.log.requests.length).toBe(requests);
    expect(f.host.log.frames.length).toBe(sent);
  } finally { await f.close(); }
});

test("a new session on the same pane takes the hint; a departed lead drops its watch", async () => {
  const f = await fixture();
  try {
    f.sync();
    await until(() => f.watched().length === 3);
    const a = f.world.agents["conv:local:a"]!;
    const agents: typeof f.world.agents = { ...f.world.agents, "conv:local:a2": { ...a, key: "conv:local:a2", previewStamp: "other" } };
    delete agents["conv:local:a"];
    delete agents["conv:local:c"];
    f.world = { ...f.world, agents };
    f.sync();
    await until(() => f.watched().some(m => "pane_id" in m && m.pane_id === "c" && !m.enabled));
    f.host.emit({ type: "conversation-changed", pane_id: "a", signature: "next" });
    f.host.emit({ type: "conversation-changed", pane_id: "c", signature: "gone" });
    await until(() => f.frames.length === 1);
    await delay(600);
    expect(f.frames).toEqual([{ type: "desk.preview.changed", agent_key: "conv:local:a2" }]);
  } finally { await f.close(); }
});

test("a reconnect re-registers interest and hints once for possibly missed changes", async () => {
  const f = await fixture();
  try {
    f.sync();
    await until(() => f.watched().length === 3);
    f.host.drop(1012);
    await until(() => f.watched().length === 6);
    await until(() => f.frames.length === 3);
    expect(f.frames).toContainEqual({ type: "desk.preview.changed", agent_key: "conv:local:c" });
  } finally { await f.close(); }
});

test("a host without detached watches gets no interest frames and relies on status", async () => {
  const f = await fixture(false);
  try {
    f.sync();
    await delay(300);
    expect(f.watched()).toEqual([]);
    expect(f.frames).toEqual([]);
  } finally { await f.close(); }
});
