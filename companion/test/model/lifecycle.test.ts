import { expect, test } from "bun:test";
import { emptyWorld, reduce } from "../../src/model";
import { machine, row } from "./roster";

const key = "conv:local:p1";

test("workspace names follow the live row on each machine and disappear with it", () => {
  const local = row({ workspaceLabel: "Atlas" });
  const remote = row({ workspaceLabel: "Lunar" });
  const start = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([local]),
    { ...machine([remote]), id: "remote", drive: false }] }).model;
  expect(start.agents[key]?.workspaceLabel).toBe("Atlas");
  expect(start.agents["conv:remote:p1"]).toMatchObject({ workspaceLabel: "Lunar", capabilities: { send: false } });

  const renamed = reduce(start, { kind: "roster", at: 1, machine: machine([row({ workspaceLabel: "Nova" })]) });
  expect(renamed.model.agents[key]).toEqual({ ...start.agents[key]!, workspaceLabel: "Nova" });
  expect(renamed.model.agents["conv:remote:p1"]).toEqual(start.agents["conv:remote:p1"]!);
  const moved = reduce(renamed.model, { kind: "roster", at: 2, machine: machine([row({ workspaceId: "other" })]) });
  expect(moved.model.agents[key]?.workspaceId).toBe("other");
  expect(moved.model.agents[key]).not.toHaveProperty("workspaceLabel");
  expect(JSON.stringify(moved.patch)).not.toContain("Nova");

  const away = reduce(start, { kind: "roster", at: 3, machine: machine([]) });
  expect(away.model.agents[key]).toMatchObject({ freshness: "away", target: null });
  expect(away.model.agents[key]).not.toHaveProperty("workspaceLabel");
  expect(reduce(away.model, { kind: "tick", at: 300003 }).model.agents[key]).toBeUndefined();
});

test("dismiss removes only the matching live occupant immediately without affecting replacements or ordinary away ghosts", () => {
  const lead = row({ status: "working" });
  const helper = row({
    paneId: "p2", terminalId: "term-p2",
    parent_pane_id: "p1", status: "working",
  });
  const peer = row({
    paneId: "p3", terminalId: "term-p3",
    status: "idle",
  });
  const start = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([lead, helper, peer])] }).model;
  expect(start.agents[key]).toBeDefined();
  expect(start.agents["conv:local:p2"]?.parentKey).toBe(key);
  expect(start.machines.local?.attention).toBe("working");

  // Mismatched terminalId / paneId / machineId must not delete the occupant.
  const wrongTerm = reduce(start, {
    kind: "dismiss", at: 10, key, machineId: "local", paneId: "p1", terminalId: "term-other",
  });
  expect(wrongTerm.model.agents[key]).toBeDefined();
  expect(wrongTerm.patch.ops).toEqual([]);

  const wrongPane = reduce(start, {
    kind: "dismiss", at: 11, key, machineId: "local", paneId: "p9", terminalId: "term-p1",
  });
  expect(wrongPane.model.agents[key]).toBeDefined();

  // Exact match deletes immediately, clears helper parentKey, and rolls up machine attention.
  const dismissed = reduce(start, {
    kind: "dismiss", at: 12, key, machineId: "local", paneId: "p1", terminalId: "term-p1",
  });
  expect(dismissed.model.agents[key]).toBeUndefined();
  expect(dismissed.patch.ops).toContainEqual({ op: "remove", collection: "agents", key });
  expect(dismissed.model.agents["conv:local:p2"]?.parentKey).toBeNull();
  expect(dismissed.model.machines.local?.attention).toBe("working");

  // Subsequent roster without the dismissed lead does not create an away ghost,
  // while a non-dismissed peer disappearing still becomes away for 5 minutes.
  const afterRoster = reduce(dismissed.model, { kind: "roster", at: 20, machine: machine([]) });
  expect(afterRoster.model.agents[key]).toBeUndefined();
  expect(afterRoster.model.agents["conv:local:p3"]).toMatchObject({
    freshness: "away", awayUntil: 20 + 5 * 60_000,
  });
  expect(afterRoster.model.machines.local?.attention).toBe("unknown");
});
