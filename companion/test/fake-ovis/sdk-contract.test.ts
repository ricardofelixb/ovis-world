import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { connect } from "../../src/ovis/connect";
import { startFakeOvis } from "./index";

async function fixture(name: string, requireToken = false) {
  const host = await startFakeOvis(name, { requireToken });
  const dir = await mkdtemp(join(tmpdir(), "fake-ovis-"));
  const env = { XDG_CONFIG_HOME: dir, OVIS_TOKEN: host.token };
  async function configure(token_env?: string) {
    await Bun.write(join(dir, "ovis-world/config.json"), JSON.stringify({ url: host.url, token_env }));
    return connect("local", env);
  }
  return { ...host, configure, async [Symbol.asyncDispose]() {
    await host.close();
    await rm(dir, { recursive: true });
  } };
}

test("the pinned SDK follows hc events without attaching or providing a token", async () => {
  await using host = await fixture("night-shift");
  const link = await host.configure();
  if (link.state !== "connected") throw new Error(link.state);
  expect(link.sessions.map(row => row.status).sort()).toEqual(["blocked", "done", "working"]);
  await using stream = link.client.events();
  const events = stream[Symbol.asyncIterator]();
  const first = (await events.next()).value;
  expect(first.kind).toBe("snapshot");
  expect(first.features).not.toContain("watch");
  host.advance(100);
  let status;
  for await (const event of stream) {
    if (event.kind === "frame" && event.frame.type === "pane-status") {
      status = event.frame;
      break;
    }
  }
  expect(status).toMatchObject({ pane_id: "p2", agent_status: "done", finish_id: 2 });
  expect((await link.client.sessions.list()).find(s => s.paneId === "p2")?.status).toBe("done");
  expect(host.log.frames.filter(f => f.type !== "role")).toEqual([]);
});

test("a dropped socket needs a fresh snapshot, not a new conversation binding", async () => {
  await using host = await fixture("reconnect");
  const link = await host.configure();
  if (link.state !== "connected") throw new Error(link.state);
  await using stream = link.client.events();
  const events = stream[Symbol.asyncIterator]();
  expect((await events.next()).value.snapshot.panes[0].agent_status).toBe("working");
  host.advance(150);
  for await (const event of stream) {
    expect(event).not.toMatchObject({ kind: "frame", frame: { type: "pane-status" } });
  }
  await using reopened = link.client.events();
  const first = (await reopened[Symbol.asyncIterator]().next()).value;
  expect(first.snapshot.panes[0]).toMatchObject({ agent_status: "done", finish_id: 1 });
  expect((await link.client.sessions.list())[0]?.target).toEqual(link.sessions[0]?.target);
});

test("only a configured credential unlocks the roster and event socket", async () => {
  await using host = await fixture("unconfirmed-identity", true);
  expect(await host.configure()).toEqual({ state: "Ovis needs a token" });
  const link = await host.configure("OVIS_TOKEN");
  if (link.state !== "connected") throw new Error(link.state);
  expect(link.sessions[0]).toMatchObject({ target: null, targetRefusal: { code: "unconfirmed" } });
  await using stream = link.client.events();
  expect((await stream[Symbol.asyncIterator]().next()).value.kind).toBe("snapshot");
  expect(JSON.stringify(host.log)).not.toContain(host.token!);
});

test("a runtime move ends the old pane watch and reopens the same conversation elsewhere", async () => {
  await using host = await fixture("runtime-move");
  const link = await host.configure();
  if (link.state !== "connected") throw new Error(link.state);
  const row = link.sessions[0]!;
  await using stream = link.client.sessions.get(row.paneId).events();
  const events = stream[Symbol.asyncIterator]();
  expect((await events.next()).value.pane.pane_id).toBe(row.paneId);
  // The SDK subscribes after processing its opening snapshot. Drain loopback I/O before stepping.
  for (let i = 0; i < 100 && host.log.frames.length < 3; i++) await Bun.sleep(0);
  expect(host.log.frames).toEqual([
    { type: "role", mode: "observe" },
    { type: "conversation-watch", pane_id: row.paneId, enabled: true, detached: true },
    { type: "prompt-watch", pane_id: row.paneId, enabled: true },
  ]);
  host.advance(100);
  await expect(events.next()).rejects.toMatchObject({ code: "prompt_watch_ended" });
  expect(await link.client.sessions.list()).toBeEmpty();
  host.advance(100);
  const [moved] = await link.client.sessions.list();
  expect(moved?.session?.value).toBe(row.session?.value);
  expect(moved?.paneId).not.toBe(row.paneId);
  expect(moved?.target?.binding).not.toBe(row.target?.binding);
});

test("a targeted SDK send succeeds only until the pane changes conversation", async () => {
  await using host = await fixture("session-switch");
  const link = await host.configure();
  if (link.state !== "connected") throw new Error(link.state);
  const row = link.sessions[0]!;
  const target = row.target!;
  const session = link.client.sessions.get(row.paneId);
  expect(await session.send("Map the sky", { target })).toMatchObject({ ok: true });
  host.advance(100);
  expect((await link.client.sessions.list())[0]?.target).not.toEqual(target);
  await expect(session.send("Keep mapping", { target })).rejects.toMatchObject({ code: "pending_target_changed" });
  const submissions = host.log.frames.filter(f => f.type === "submit");
  expect(submissions.map(f => f.expected_target)).toEqual([target.binding, target.binding]);
  expect(submissions.every(f => f.agent_only)).toBeTrue();
});

test("the SDK distinguishes refused sends from uncertain delivery", async () => {
  await using host = await fixture("send-errors");
  const link = await host.configure();
  if (link.state !== "connected") throw new Error(link.state);
  const row = link.sessions[0]!;
  const session = link.client.sessions.get(row.paneId);
  for (const [code, kind] of [["pending_target_changed", "conflict"], ["session_target_unsupported", "unsupported"], ["outcome_unknown", "outcome_unknown"]]) {
    await expect(session.send("Map the sky", { target: row.target! })).rejects.toMatchObject({ code, kind });
    host.advance(100);
  }
  expect(host.log.frames.filter(f => f.type === "submit")).toHaveLength(3);
});
