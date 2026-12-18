import { expect, test } from "bun:test";
import { emptyWorld, reduce } from "../../src/model";
import { machine, row } from "./roster";

const parent = row({ status: "working" });
const child = row({ paneId: "p2", terminalId: "t2", workspaceId: "north", target: null, parent_pane_id: "p1", status: "blocked" });
const other = { ...machine([row({ target: null, status: "done" })]), id: "remote" };
const initial = () => reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [other, machine([child, parent])] }).model;

test("helpers resolve in either order on their own PC and detach on roster changes", () => {
  const model = initial();
  expect(model.agents["conv:local:orbit"]!.helpers).toEqual(["term:local:p2"]);
  expect(model.agents["term:local:p2"]!.parentKey).toBe("conv:local:orbit");
  expect(model.agents["term:remote:p1"]!.helpers).toEqual([]);
  const next = reduce(model, { kind: "roster", at: 1, machine: machine([parent, { ...child, parent_pane_id: undefined }]) });
  expect(next.model.agents["term:local:p2"]!.parentKey).toBeNull();
  expect(next.model.agents["conv:local:orbit"]!.helpers).toEqual([]);
  expect(model.agents["conv:local:orbit"]!.helpers).toHaveLength(1);
  expect(next.model.machines.remote).toBe(model.machines.remote!);
});

test("machine and workspace rollups follow shown status, excluding offline rows", () => {
  const model = initial();
  expect(model.machines.local).toMatchObject({ attention: "blocked", workspaces: { w: "working", north: "blocked" } });
  const next = reduce(model, { kind: "frame", machineId: "local", at: 1,
    frame: { type: "pane-status", pane_id: "p2", agent_status: "idle" } }).model;
  expect(next.machines.local).toMatchObject({ attention: "working", workspaces: { w: "working", north: "idle" } });
  const offline = reduce(next, { kind: "roster", at: 2, machine: { ...machine([parent]), state: "disconnected" } }).model;
  expect(offline.machines.local).toMatchObject({ freshness: "stale", attention: "unknown" });
  expect(offline.agents["conv:local:orbit"]).toMatchObject({ freshness: "stale", target: null, capabilities: { send: false } });
  expect(offline.machines.remote!.attention).toBe("done");
});
