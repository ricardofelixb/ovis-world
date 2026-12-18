import { expect, test } from "bun:test";
import { emptyWorld, reduce } from "../../src/model";
import { machine, row } from "./roster";
import { replay } from "./replay";

const key = "conv:local:orbit";

test("a runtime move keeps identity but has no binding between confirmed rosters", async () => {
  const [first, moving, landed] = await replay("runtime-move");
  const old = first!.agents[key]!;
  expect(old.paneId).toBe("p1");
  expect(moving!.agents[key]).toMatchObject({ freshness: "away", target: null, capabilities: { send: false } });
  expect(landed!.agents[key]).toMatchObject({ paneId: "p2", terminalId: "term-p2", target: { paneId: "p2" } });
  expect(landed!.agents[key]!.target!.binding).not.toBe(old.target!.binding);
});

test("a switch leaves an inert record for exactly five minutes", async () => {
  const [, switched] = await replay("session-switch");
  expect(switched!.agents["conv:local:lunar"]).toMatchObject({ paneId: "p1", freshness: "live" });
  expect(switched!.agents[key]).toMatchObject({ freshness: "away", target: null,
    capabilities: { send: false, view: false, speak: false, dictate: false, seen: false } });
  const next = reduce(switched!, { kind: "frame", at: 300099, machineId: "local",
    frame: { type: "pane-status", pane_id: "p1", agent_status: "blocked" } }).model;
  expect(next.agents[key]!.needsYou).toBe(false);
  expect(next.agents["conv:local:lunar"]!.needsYou).toBe(true);
  const expired = reduce(next, { kind: "tick", at: 300100 });
  expect(expired.model.agents[key]).toBeUndefined();
  expect(expired.patch.ops).toContainEqual({ op: "remove", collection: "agents", key });
});

test("drop discards all targets and rejects partial refresh until a new snapshot", async () => {
  const [, dropped, rebuilt] = await replay("reconnect");
  expect(dropped!.agents[key]).toMatchObject({ freshness: "stale", target: null, capabilities: { send: false } });
  expect(dropped!.machines.local!.freshness).toBe("stale");
  expect(rebuilt!.agents[key]).toMatchObject({ freshness: "live", attention: "done", target: { paneId: "p1" } });
  const partial = reduce(dropped!, { kind: "roster", at: 110, machine: machine([row()]) });
  expect(partial.model.agents[key]!.target).toBeNull();
  const fresh = reduce(partial.model, { kind: "snapshot", at: 150, machines: [machine([row({ target: null })])] });
  expect(Object.keys(fresh.model.agents)).toEqual(["term:local:p1"]);
  expect(fresh.model.needsSnapshot).toBe(false);
});

test("a revision gap or missed events invalidates every PC and requests a snapshot", () => {
  const start = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([row()]),
    { ...machine([row({ target: null })]), id: "remote" }] }).model;
  for (const event of [
    { kind: "tick", baseRev: 0 }, { kind: "tick", baseRev: 2 }, { kind: "missed", dropped: 1 },
    { kind: "snapshot", baseRev: 0, machines: [machine([row()])] },
  ] as const) {
    const { model, patch } = reduce(start, { ...event, at: 100 });
    expect(patch).toMatchObject({ baseRev: 1, rev: 2, needsSnapshot: true });
    expect(Object.values(model.agents).every(a => a.target === null && a.freshness === "stale")).toBe(true);
    expect(Object.values(model.machines).every(m => m.freshness === "stale")).toBe(true);
  }
});
