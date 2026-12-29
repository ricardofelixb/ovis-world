import { expect, test } from "bun:test";
import {
  contextPercentFrom, emptyWorld, paneSnippet, reduce, sanitizePlan, type RosterRow,
} from "../../src/model";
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

test("model validates live role, plan, contextPercent, modelLabel and backgroundTasks", () => {
  const full = world({
    agentRole: "implement",
    plan: { done: 2, total: 5, current: "  \x1b[36mWrite\ttests\u202e  " },
    contextPercent: 68.4,
    modelLabel: "  \x1b[32mclaude-sonnet-4-5-extra-long-model-name\x1b[0m  ",
    backgroundTasks: 3,
  }).agents[key]!;
  expect(full.agentRole).toBe("implement");
  expect(full.plan).toEqual({ done: 2, total: 5, current: "Write tests" });
  expect(full.contextPercent).toBe(68);
  expect(full.modelLabel).toBe("claude-sonnet-4-5-extra-long-mod");
  expect(full.modelLabel!.length).toBeLessThanOrEqual(32);
  expect(full.backgroundTasks).toBe(3);

  const zeroCtx = world({ contextPercent: 0 }).agents[key]!;
  expect(zeroCtx.contextPercent).toBe(0);

  const invalid = world({
    agentRole: "unknown" as unknown as RosterRow["agentRole"],
    plan: { done: 6, total: 5, current: "Overflow" },
    contextPercent: 101,
    modelLabel: " \x1b[31m\t\u202e ",
    backgroundTasks: 0,
  }).agents[key]!;
  expect(invalid).not.toHaveProperty("agentRole");
  expect(invalid).not.toHaveProperty("plan");
  expect(invalid).not.toHaveProperty("contextPercent");
  expect(invalid).not.toHaveProperty("modelLabel");
  expect(invalid).not.toHaveProperty("backgroundTasks");

  expect(sanitizePlan({ done: 0, total: 3, current: null })).toEqual({ done: 0, total: 3 });
  expect(sanitizePlan({ done: -1, total: 3, current: "Bad" })).toBeUndefined();
  expect(sanitizePlan({ done: 1, total: 0, current: "Bad" })).toBeUndefined();
  expect(contextPercentFrom({ used: 136000, window: 200000 })).toBe(68);
  expect(contextPercentFrom({ used: 250000, window: 200000 })).toBe(100);
  expect(contextPercentFrom({ used: 0, window: 200000 })).toBe(0);
  expect(contextPercentFrom({ used: 5000, window: null }, { "agent.context": 42.6 })).toBe(43);
  expect(contextPercentFrom(undefined, { "agent.context": 0 })).toBe(0);
  expect(contextPercentFrom(undefined, { "agent.context": 120 })).toBeUndefined();
  expect(contextPercentFrom(undefined, { "agent.context": "68" })).toBeUndefined();
  expect(contextPercentFrom(null, { "agent.context": 55 })).toBe(55);
  expect(contextPercentFrom(null)).toBeUndefined();
});

test("paneSnippet falls back to terminal_title_stripped or terminal_title only when informative", () => {
  const skip = ["Auth refactor", "codex", "Observatory", "local", "w", "p1", "term-p1"];
  expect(paneSnippet({
    agent_message: "Direct message",
    plan: { done: 1, total: 2, current: "Plan step" },
    terminal_title_stripped: "Fallback title",
  }, skip)).toBe("Direct message");

  expect(paneSnippet({
    plan: { done: 1, total: 2, current: "Plan step" },
    terminal_title_stripped: "Fallback title",
  }, skip)).toBe("1/2 · Plan step");

  expect(paneSnippet({
    terminal_title_stripped: "  \x1b[32mRunning\tvitest\u202e  ",
    terminal_title: "Ignored raw title",
  }, skip)).toBe("Running vitest");

  expect(paneSnippet({
    terminal_title_stripped: "   ",
    terminal_title: "Checking PR comments",
  }, skip)).toBe("Checking PR comments");

  for (const noisy of [
    "Auth refactor",
    "auth refactor",
    "CODEX",
    "Observatory",
    "term-p1",
    "/home/alex/projects/demo",
    "~/Projects/ovis",
    "~",
    "./src/index.ts",
    "../parent",
    "C:\\Users\\alex\\repo",
    "alex@workstation:~/repo",
    "companion/src/model/index.ts",
  ]) {
    expect(paneSnippet({ terminal_title_stripped: noisy }, skip)).toBeUndefined();
  }
});

test("pane-status updates and clears plan, contextPercent and backgroundTasks without spurious patches", () => {
  const start = world({
    status: "working",
    plan: { done: 1, total: 4, current: "Init" },
    contextPercent: 25,
    backgroundTasks: 1,
  });
  const event = { kind: "frame", machineId: "local", at: 1 } as const;

  const sameCtx = reduce(start, {
    ...event,
    frame: { type: "pane-status", pane_id: "p1", agent_status: "working", context: { used: 50000, window: 200000 } },
  });
  expect(sameCtx.patch.ops).toEqual([]);

  const updated = reduce(start, {
    ...event,
    frame: {
      type: "pane-status",
      pane_id: "p1",
      agent_status: "working",
      plan: { done: 3, total: 4, current: "Verify card" },
      context: { used: 140000, window: 200000 },
      background_tasks: 2,
    },
  });
  expect(updated.model.agents[key]).toMatchObject({
    plan: { done: 3, total: 4, current: "Verify card" },
    snippet: "3/4 · Verify card",
    contextPercent: 70,
    backgroundTasks: 2,
  });
  expect(updated.patch.ops.length).toBe(1);

  const repeat = reduce(updated.model, {
    ...event,
    frame: {
      type: "pane-status",
      pane_id: "p1",
      agent_status: "working",
      plan: { done: 3, total: 4, current: "Verify card" },
      context: { used: 140000, window: 200000 },
      background_tasks: 2,
    },
  });
  expect(repeat.patch.ops).toEqual([]);

  const cleared = reduce(updated.model, {
    ...event,
    frame: {
      type: "pane-status",
      pane_id: "p1",
      agent_status: "done",
      plan: null,
      context: null,
      background_tasks: 0,
    },
  });
  expect(cleared.model.agents[key]).not.toHaveProperty("plan");
  expect(cleared.model.agents[key]).not.toHaveProperty("snippet");
  expect(cleared.model.agents[key]).not.toHaveProperty("contextPercent");
  expect(cleared.model.agents[key]).not.toHaveProperty("backgroundTasks");
});

test("quota updates and clears in patches without changing another agent or creating a finish", () => {
  const first = row({ quota: "1h", effort: "high" });
  const second = row({ paneId: "p2", terminalId: "term-p2", conversationId: "luna",
    target: { machineId: "local", paneId: "p2", binding: "opaque-2" }, quota: "2h" });
  const snapshot = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([first, second])] }).model;
  const update = (from: typeof snapshot, quota?: string) => reduce(from, {
    kind: "roster", at: 1, machine: machine([row({ quota, effort: "high" }), second]),
  });
  const changed = update(snapshot, "30 min");
  expect(changed.model.agents[key]?.quota).toBe("30 min");
  const cleared = update(changed.model);
  expect(cleared.model.agents[key]).not.toHaveProperty("quota");
  for (const { model, patch } of [changed, cleared]) {
    expect(model.agents["conv:local:luna"]).toEqual(snapshot.agents["conv:local:luna"]!);
    const updated = model.agents[key]!;
    expect(updated.finish).toBeNull();
    expect(patch.ops.find(op => op.collection === "agents" && op.key === key)).toEqual({
      op: "put", collection: "agents", key, value: updated,
    });
  }
});

test("unavailable clears all live metadata on drop, offline machine and away agents", () => {
  const start = world({
    status: "working",
    snippet: "Sensitive live step",
    agentRole: "review",
    plan: { done: 2, total: 3, current: "Secret step" },
    contextPercent: 77,
    modelLabel: "claude-opus-4-6",
    effort: "high",
    quota: "1h",
    backgroundTasks: 4,
  });

  for (const result of [
    reduce(start, { kind: "drop", at: 1 }),
    reduce(start, { kind: "roster", at: 1, machine: machine([]) }),
    reduce(start, { kind: "roster", at: 1, machine: { ...machine([]), state: "disconnected" } }),
  ]) {
    const agent = result.model.agents[key]!;
    for (const field of ["snippet", "agentRole", "plan", "contextPercent", "modelLabel", "effort", "quota", "backgroundTasks"] as const) {
      expect(agent).not.toHaveProperty(field);
    }
    const serialized = JSON.stringify(result);
    expect(serialized).not.toContain("Secret step");
    expect(serialized).not.toContain("claude-opus-4-6");
  }
});
