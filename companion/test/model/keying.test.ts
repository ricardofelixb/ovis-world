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

test("an unconfirmed occupant keeps the host's reason but no send target", () => {
  const refusal = { code: "unverified", message: "Select a conversation first" };
  expect(project({ target: null, targetRefusal: refusal, displayLabel: "Desk agent" })).toMatchObject({
    key: "term:local:p1", keyKind: "term", label: "Terminal", target: null, refusal,
    capabilities: { send: false, view: true },
  });
});

test("only a matching confirmed selection can send, independently of observer attach", () => {
  const target = row().target!;
  expect(project({})).toMatchObject({
    key: "conv:local:orbit", keyKind: "conv", label: "Codex", target,
    capabilities: { send: true, view: true, speak: false, dictate: false },
  });
  expect(project({ displayLabel: "Desk agent" }).label).toBe("Desk agent");
  for (const mismatch of [{ paneId: "p2" }, { machineId: "remote" }, { binding: "" }]) {
    expect(project({ target: { ...target, ...mismatch } }).target).toBeNull();
  }
  expect(project({ targetRefusal: { code: "busy", message: "Busy" } }).capabilities.send).toBe(false);
  expect(project({ session: null, conversationId: "verified" }).key).toBe("conv:local:verified");
  const model = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [{
    ...machine([row()]), drive: false, observeAck: false, speechInstalled: true, voiceConfigured: true,
  }] }).model;
  expect(model.agents["conv:local:orbit"]!.capabilities).toMatchObject({
    send: false, view: false, speak: true, dictate: true,
  });
});

test("installing or removing the engine updates every live machine and agent, and no other", () => {
  const remote = (paneId: string) => row({ paneId, terminalId: `term-${paneId}`, conversationId: paneId, target: { machineId: "sky", paneId, binding: "b" } });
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
