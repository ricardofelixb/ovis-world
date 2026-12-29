import { expect, test } from "bun:test";
import { emptyWorld, reduce, type RosterRow } from "../../src/model";
import { machine, row } from "./roster";

function project(change: Partial<RosterRow>) {
  const before = emptyWorld();
  const result = reduce(before, { kind: "snapshot", machines: [machine([row(change)])], at: 0 });
  expect(before).toEqual(emptyWorld());
  const agent = Object.values(result.model.agents)[0]!;
  expect(result.patch).toMatchObject({ baseRev: 0, rev: 1 });
  expect(result.patch.ops).toContainEqual({ op: "put", collection: "agents", key: agent.key, value: agent });
  return agent;
}

test("installing or removing the engine updates every live machine and agent, and no other", () => {
  const remote = (paneId: string) => row({ paneId, terminalId: `term-${paneId}` });
  const sky = { ...machine([remote("p2")]), id: "sky" };
  let model = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([row()]), { ...machine([remote("p1"), remote("p2")]), id: "sky" },
    { ...machine([]), id: "off", state: "disconnected" }] }).model;
  model = reduce(model, { kind: "roster", at: 1, machine: sky }).model; // p1 is away now
  const speaks = () => [Object.values(model.machines).map(m => !!m.speech), Object.values(model.agents).map(a => a.capabilities.speak)];
  expect(speaks()).toEqual([[false, false, false], [false, false, false]]);
  const installed = reduce(model, { kind: "speech", at: 2, enabled: true });
  model = installed.model;
  expect(speaks()).toEqual([[true, true, false], [true, false, true]]);
  expect(installed.patch.ops).toHaveLength(4);
  expect(reduce(model, { kind: "speech", at: 3, enabled: true }).patch.ops).toBeEmpty();
  model = reduce(model, { kind: "speech", at: 4, enabled: false }).model;
  expect(speaks()).toEqual([[false, false, false], [false, false, false]]);
  expect(model.machines.local).not.toHaveProperty("speech");
});
