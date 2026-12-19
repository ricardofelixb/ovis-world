import { expect, test } from "bun:test";
import { emptyWorld, reduce, type RosterRow } from "../../src/model";
import { machine, row } from "./roster";

const key = "conv:local:orbit";

function world(fields: Partial<RosterRow>) {
  return reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([row(fields)])] }).model;
}

test("roster snippets sanitize ANSI, control characters and cap length to 160 chars", () => {
  const clean = world({ snippet: "  \x1b[32mRunning\ttests\nfor\r\nidle\u202e screen\x1b[0m  " }).agents[key]!;
  expect(clean.snippet).toBe("Running tests for idle screen");

  const blank = world({ snippet: " \x1b[31m\t\n\u202e " }).agents[key]!;
  expect(blank).not.toHaveProperty("snippet");

  const long = world({ snippet: "a".repeat(159) + "🌕extra" }).agents[key]!;
  expect(long.snippet).toBe("a".repeat(159));
  expect(long.snippet!.length).toBeLessThanOrEqual(160);

  const exact = world({ snippet: "x".repeat(160) + "overflow" }).agents[key]!;
  expect(exact.snippet).toBe("x".repeat(160));
});

test("pane-status frames update or clear snippet from plan without disturbing unrelated frames", () => {
  const start = world({ status: "working", snippet: "Starting build" });
  const event = { kind: "frame", machineId: "local", at: 1 } as const;

  const unchanged = reduce(start, { ...event, frame: { type: "pane-status", pane_id: "p1", agent_status: "working" } });
  expect(unchanged.model.agents[key]?.snippet).toBe("Starting build");
  expect(unchanged.patch.ops).toEqual([]);

  const withPlan = reduce(start, {
    ...event,
    frame: {
      type: "pane-status",
      pane_id: "p1",
      agent_status: "working",
      plan: { done: 2, total: 5, current: " \x1b[36mRefactor\nidle card\u202e " },
    },
  });
  expect(withPlan.model.agents[key]?.snippet).toBe("2/5 · Refactor idle card");
  expect(withPlan.patch.ops.length).toBe(1);

  const samePlan = reduce(withPlan.model, {
    ...event,
    frame: {
      type: "pane-status",
      pane_id: "p1",
      agent_status: "working",
      plan: { done: 2, total: 5, current: "Refactor idle card" },
    },
  });
  expect(samePlan.patch.ops).toEqual([]);

  const countOnly = reduce(withPlan.model, {
    ...event,
    frame: {
      type: "pane-status",
      pane_id: "p1",
      agent_status: "done",
      plan: { done: 5, total: 5, current: null },
    },
  });
  expect(countOnly.model.agents[key]?.snippet).toBe("5/5 steps");
  expect(countOnly.model.agents[key]?.attention).toBe("done");

  const cleared = reduce(countOnly.model, {
    ...event,
    frame: { type: "pane-status", pane_id: "p1", agent_status: "done", plan: null },
  });
  expect(cleared.model.agents[key]).not.toHaveProperty("snippet");
  expect(cleared.patch.ops.length).toBe(1);
});

test("unavailable clears snippet on drop, offline machine, and away agents", () => {
  const start = world({ status: "working", snippet: "Sensitive live step" });
  expect(start.agents[key]?.snippet).toBe("Sensitive live step");

  const dropped = reduce(start, { kind: "drop", at: 1 });
  expect(dropped.model.agents[key]?.freshness).toBe("stale");
  expect(dropped.model.agents[key]).not.toHaveProperty("snippet");
  expect(JSON.stringify(dropped)).not.toContain("Sensitive live step");

  const away = reduce(start, { kind: "roster", at: 1, machine: machine([]) });
  expect(away.model.agents[key]?.freshness).toBe("away");
  expect(away.model.agents[key]).not.toHaveProperty("snippet");
  expect(JSON.stringify(away)).not.toContain("Sensitive live step");

  const ignoredFrame = reduce(away.model, {
    kind: "frame",
    at: 2,
    machineId: "local",
    frame: { type: "pane-status", pane_id: "p1", agent_status: "working", plan: { done: 1, total: 2, current: "Leaked" } },
  });
  expect(ignoredFrame.model.agents[key]).not.toHaveProperty("snippet");

  const offline = reduce(start, { kind: "roster", at: 1, machine: { ...machine([]), state: "disconnected" } });
  expect(offline.model.agents[key]?.freshness).toBe("stale");
  expect(offline.model.agents[key]).not.toHaveProperty("snippet");
});
