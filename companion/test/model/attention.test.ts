import { expect, test } from "bun:test";
import { emptyWorld, reduce, type RosterRow } from "../../src/model";
import { seenTurnOf, shownStatusOfWord } from "../../src/model/status";
import { machine, row } from "./roster";

function world(fields: Partial<RosterRow>) {
  return reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([row(fields)])] }).model;
}
const key = "conv:local:orbit";

test("an absent or invalid seen label is different from an explicit zero", () => {
  expect(seenTurnOf(undefined)).toBeNull();
  expect(seenTurnOf({ "herdr.seen": "" })).toBeNull();
  expect(shownStatusOfWord("idle", 3, {})).toBe("idle");
  expect(shownStatusOfWord("idle", 3, { "herdr.seen": "0" })).toBe("done");
});

test("the seen label compares terminal turns, not bridge finish IDs", () => {
  for (const [status, turn, expected] of [
    ["done", 5, "idle"], ["idle", 6, "done"], ["working", 5, "working"],
    ["waiting", 5, "waiting"], ["blocked", 6, "blocked"], ["future", 6, "unknown"], ["constructor", 6, "unknown"],
  ] as const) {
    const agent = world({ status, turn, labels: { "herdr.seen": "5" }, finish_id: 7 }).agents[key]!;
    expect(agent.attention).toBe(expected);
    expect(agent.needsYou).toBe(status === "blocked");
    expect(agent.finish).toBeNull();
  }
});

test("pane-status repeats preserve the roster's seen turn and finish until a new finish arrives", () => {
  const finish = { finish_id: 4, finish_epoch: "e" };
  const event = { kind: "frame", machineId: "local", at: 1 } as const;
  for (const [word, turn, attention] of [["done", 3, "idle"], ["idle", 6, "done"]] as const) {
    let model = world({ status: word, turn, labels: { "herdr.seen": "5", where: "private" }, ...finish });
    const expected = model.agents[key]!;
    const frame = { type: "pane-status", pane_id: "p1", agent_status: word } as const;
    for (const extra of [finish, { plan: null }, { context: null }, { background_tasks: 2 }]) {
      model = reduce(model, { ...event, frame: { ...frame, ...extra } }).model;
      expect(model.agents[key]).toMatchObject({ attention, mood: expected.mood, finish: expected.finish });
      expect(model.machines.local!.attention).toBe(attention);
      expect(JSON.stringify(model)).not.toContain("private");
    }
    const next = reduce(model, { ...event, frame: { ...frame, ...finish, finish_id: 5, agent_status: "done" } });
    expect(next.model.agents[key]).toMatchObject({ attention: "done", mood: "happy", finish: { id: 5 } });
  }
});

test("a live status change uses only a matching source clock and prefers hub time", () => {
  const event = { kind: "frame", at: 1, machineId: "local" } as const;
  const frame = { type: "pane-status", pane_id: "p1", agent_status: "done",
    core_status_time: { state: "done", status_ms: 123 } } as const;
  const start = world({ status: "working", changed_at: 10 });
  const done = reduce(start, { ...event, frame }).model;
  expect(done.agents[key]?.changedAt).toBe(123);
  const hub = reduce(done, { ...event, frame: { ...frame, changed_at: 124 } }).model;
  expect(hub.agents[key]?.changedAt).toBe(124);
  const next = reduce(hub, { ...event, frame: { ...frame, agent_status: "idle" } }).model;
  expect(next.agents[key]?.changedAt).toBeUndefined();
});

test("a prompt alone needs attention and prevents sending until cleared", () => {
  const prompt = { kind: "prompt", machineId: "local", paneId: "p1", pending: true, at: 1 } as const;
  const { model } = reduce(world({}), prompt);
  expect(model.agents[key]).toMatchObject({ needsYou: true, capabilities: { send: false } });
  expect(reduce(model, { ...prompt, pending: false, at: 2 }).model.agents[key]).toMatchObject({
    needsYou: false, capabilities: { send: true },
  });
});

test("only a matching seen finish clears done, and no answer is retained", () => {
  const start = world({ status: "done", finish_epoch: "shift", finish_id: 2 });
  const finish = { pc: "local", epoch: "shift", pane: "p1", id: 2 };
  expect(start.agents[key]!.finish).toEqual(finish);
  const seen = { kind: "seen", at: 1, finishes: [{ ...finish, epoch: "old" }, { ...finish, id: 1 }] } as const;
  const next = reduce(start, seen).model;
  expect(next.agents[key]!.attention).toBe("done");
  const cleared = reduce(next, { ...seen, finishes: [{ ...finish, answer: "private" }] }).model;
  expect(cleared.agents[key]!.attention).toBe("idle");
  expect(JSON.stringify(cleared)).not.toContain("private");
});

test("a status refresh cannot reopen a seen finish or dismiss an outstanding card", () => {
  const fields = { status: "done", finish_epoch: "shift", finish_id: 2 };
  const pending = reduce(world(fields), { kind: "prompt", machineId: "local", paneId: "p1", pending: true, at: 1 }).model;
  const seen = reduce(pending, { kind: "seen", finishes: [pending.agents[key]!.finish!], at: 2 }).model;
  const refresh = reduce(seen, { kind: "roster", machine: machine([row({ ...fields, labels: { where: "Observatory" } })]), at: 3 }).model;
  expect(refresh.agents[key]).toMatchObject({ attention: "idle", needsYou: true, capabilities: { send: false } });
  const repeat = reduce(refresh, { kind: "frame", machineId: "local", at: 4,
    frame: { type: "pane-status", pane_id: "p1", agent_status: "done", finish_epoch: "shift", finish_id: 2 } }).model;
  expect(repeat.agents[key]!.attention).toBe("idle");
  const next = reduce(repeat, { kind: "roster", machine: machine([row({ ...fields, finish_id: 3,
    target: { ...row().target!, binding: "new selection" } })]), at: 5 }).model;
  expect(next.agents[key]).toMatchObject({ attention: "done", needsYou: false, capabilities: { send: true } });
});
