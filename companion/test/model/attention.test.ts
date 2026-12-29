import { expect, test } from "bun:test";
import { emptyWorld, reduce, type RosterRow } from "../../src/model";
import { seenTurnOf, shownStatusOfWord } from "../../src/model/status";
import { machine, row } from "./roster";

function world(fields: Partial<RosterRow>) {
  return reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([row(fields)])] }).model;
}
const key = "conv:local:p1";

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
