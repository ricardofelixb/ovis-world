import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { emptyWorld, reduce, type AgentRecord } from "../../src/model";
import { discover } from "../../src/ovis/discovery";
import { probeSpeech } from "../../src/ovis/extensions/speech";
import { createHttpTransport } from "../../src/ovis/sdk";
import { startFakeOvis } from "../fake-ovis";
import { snapshot } from "../fake-ovis/scenario";

test("confirmed Claude desks use fresh passive names when only the socket reports a session", async () => {
  const roster = ["a", "b"].map(pane => ({ pane, conversation: `private-${pane}`, status: "idle" as const }));
  const current = snapshot(roster, 1);
  const panes = current.panes.map(p => ({ ...p, agent: "claude", label: "Old occupant",
    agent_session: { ...p.agent_session!, agent: "claude", source: "ovis:claude" } }));
  const socket = { ...current, panes, agents: panes };
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] }, {
    trace: (_, frame) => { if (frame.type === "snapshot") frame.snapshot = socket; },
  });
  const owner = new AbortController();
  const passive = panes.map(p => ({ ...p, agent_session: undefined, label: `Desk ${p.pane_id}` }));
  const updates = [
    passive, passive.map(p => ({ ...p, label: "Renamed" })), passive.map(p => ({ ...p, label: "" })),
    panes, passive.map(p => ({ ...p, terminal_id: "reused" })), passive.map(p => ({ ...p, agent: "pi" })),
    passive.map(p => ({ ...p, label: `private-${p.pane_id}` })),
  ];
  const seen: AgentRecord[][] = [];
  let reads = 0;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    if (!String(input).includes("/api/session/passive")) return fetch(input, init);
    const list = String(input).endsWith("?targets=1");
    if (!list) reads++;
    const rows = list ? passive : updates[seen.length];
    return Response.json({ snapshot: { ...current, panes: rows, agents: rows }, targets: { a: "opaque-a", b: "opaque-b" } });
  }, { preconnect: fetch.preconnect });
  try {
    let world = emptyWorld();
    await discover(AbortSignal.any([owner.signal, AbortSignal.timeout(2000)]), event => {
      world = reduce(world, event).model;
      seen.push(Object.values(world.agents));
      if (seen.length === updates.length) owner.abort();
      else if (seen.length <= 2) host.emit({ type: "session-changed" });
      else host.emit({ type: "snapshot", snapshot: socket });
    }, () => {}, undefined, { url: host.url, fetchImpl });
    expect(seen.map(rows => rows.map(a => a.paneName))).toEqual([
      ["Desk a", "Desk b"], ["Renamed", "Renamed"], ...updates.slice(2).map(() => [undefined, undefined]),
    ]);
    expect(reads).toBe(updates.length);
    const first = seen[0]![0]!;
    expect(first).toMatchObject({ label: "Desk a", target: { binding: "opaque-a" }, capabilities: { send: true } });
    expect(first.key).toMatch(/^selection:local:[a-f0-9]{64}$/);
    expect(seen[1]![0]).toEqual({ ...first, label: "Renamed", paneName: "Renamed" });
    expect(seen[2]![0]?.label).toBe("claude");
  } finally {
    await host.close();
  }
});

test("pane renames follow session changes without confirming an unverified terminal", async () => {
  const roster = [{ pane: "a", conversation: "orbit", status: "idle" as const, confirmed: false }];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  const owner = new AbortController();
  const current = snapshot(roster, 1);
  const labels = ["Turborepo análisis", "Phase 3 CI & Secrets", ""];
  const seen: (AgentRecord | undefined)[] = [];
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    if (String(input).endsWith("/api/session/passive")) {
      return Response.json({ snapshot: { ...current, panes: current.panes.map(p => ({ ...p, label: labels.shift(), title: "Private title" })) } });
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  try {
    let world = emptyWorld();
    await discover(AbortSignal.any([owner.signal, AbortSignal.timeout(2000)]), event => {
      world = reduce(world, event).model;
      seen.push(world.agents["term:local:a"]);
      if (labels.length) host.emit({ type: "session-changed" });
      else owner.abort();
    }, () => {}, undefined, { url: host.url, fetchImpl });
    const [initial, named, renamed, cleared] = seen;
    expect(initial).toMatchObject({ label: "Terminal", workspaceLabel: "Observatory", target: null,
      refusal: { code: "unconfirmed" }, capabilities: { send: false } });
    expect(named).toEqual({ ...initial!, paneName: "Turborepo análisis" });
    expect(renamed).toEqual({ ...initial!, paneName: "Phase 3 CI & Secrets" });
    expect(cleared).toEqual(initial);
  } finally {
    await host.close();
  }
});

test("only a custom name on the matching single-pane tab can stand in for a missing pane label", async () => {
  const roster = [{ pane: "a", conversation: "orbit", status: "idle" as const }];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  const owner = new AbortController();
  const current = snapshot(roster, 1);
  const pane = { ...current.panes[0]!, terminal_title: "Private title", cwd: "/private" };
  const tab = { ...current.tabs[0]!, label: "  Night\tshift\u202e ", number: 7 };
  const named = { ...current, panes: [pane], tabs: [tab] };
  const rejected = [
    ...["", "1", "7", "t", "term-a", "orbit", "orbit-1", "SECRET=value", "a".repeat(81) + "/private"]
      .map(label => ({ ...named, tabs: [{ ...tab, label }] })),
    { ...named, tabs: [{ ...tab, pane_count: 2 }] },
    { ...named, panes: [pane, { ...pane, pane_id: "other" }] },
    { ...named, tabs: [{ ...tab, workspace_id: "other" }] },
    { ...named, tabs: [{ ...tab, tab_id: "other" }] },
    { ...named, tabs: [{ ...tab, tab_id: "other" }], panes: [{ ...pane, tab_id: "other" }] },
    { ...named, panes: [{ ...pane, agent_session: { ...pane.agent_session!, selection: "new" } }] },
  ];
  const next = [named, { ...named, panes: [{ ...pane, label: "Pane first" }] },
    { ...named, tabs: [{ ...tab, label: "Renamed" }] }, ...rejected];
  const seen: (AgentRecord | undefined)[] = [];
  try {
    let world = emptyWorld();
    await discover(AbortSignal.any([owner.signal, AbortSignal.timeout(2000)]), event => {
      world = reduce(world, event).model;
      seen.push(world.agents["conv:local:orbit"]);
      const update = next.shift();
      if (update) host.emit({ type: "snapshot", snapshot: update });
      else owner.abort();
    }, () => {}, undefined, { url: host.url });
    expect(seen.map(a => a?.paneName)).toEqual([undefined, "Night shift", "Pane first", "Renamed", ...rejected.map(() => undefined)]);
    expect(seen[1]?.label).toBe("Night shift");
    expect(seen.slice(4).every(a => a?.label === "codex")).toBeTrue();
  } finally {
    await host.close();
  }
});

test("only live matching panes supply names, including for confirmed conversations", async () => {
  const roster = [{ pane: "a", conversation: "orbit", status: "idle" as const }];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  const owner = new AbortController();
  const current = snapshot(roster, 1);
  const pane = { ...current.panes[0]!, label: "Fix terminal scaling" };
  const rejected = [
    ...["/home/private", "C:\\private", "SECRET=value", "term:local:a", "local", "term-a", "a", "w", "t",
      "orbit", pane.agent_session!.selection!, "\x00\u202e"].map(label => ({ ...pane, label })),
    { ...pane, workspace_id: "other" }, { ...pane, terminal_id: "reused" },
    // A queued snapshot can predate a new occupant in the very same terminal.
    { ...pane, agent_session: { ...pane.agent_session!, value: "previous" } },
  ];
  const next = [{ ...pane, label: "  \x1b[31mFix\tterminal\nscaling\u202e  " }, ...rejected, pane];
  try {
    let world = emptyWorld();
    const seen: (AgentRecord | undefined)[] = [];
    await discover(AbortSignal.any([owner.signal, AbortSignal.timeout(2000)]), event => {
      world = reduce(world, event).model;
      seen.push(world.agents["conv:local:orbit"]);
      const update = next.shift();
      if (update) host.emit({ type: "snapshot", snapshot: { ...current, panes: [update] } });
      else owner.abort();
    }, () => {}, undefined, { url: host.url });
    expect(seen.map(a => a?.paneName)).toEqual([undefined, pane.label, ...rejected.map(() => undefined), pane.label]);
    expect(seen.slice(2, -1).map(a => a?.label)).toEqual(rejected.map(() => "codex"));
    expect(world.agents["conv:local:orbit"]).toMatchObject({ label: pane.label, capabilities: { send: true } });
    for (const event of [{ kind: "drop", at: 1 }, { kind: "roster", at: 1, machine: {
      id: "local", name: "Observatory", state: "connected", rows: [],
    } }] as const) {
      const result = reduce(world, event);
      expect(JSON.stringify(result)).not.toContain(pane.label);
      expect(result.model.agents["conv:local:orbit"]).toMatchObject({ target: null, capabilities: { send: false } });
    }
  } finally {
    await host.close();
  }
});

test("discovery projects only the matching workspace's safe display name on each snapshot", async () => {
  const roster = [
    { pane: "a", conversation: "orbit", status: "idle" as const },
    { pane: "b", conversation: "hidden", status: "idle" as const, confirmed: false },
  ];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  const owner = new AbortController();
  try {
    const current = snapshot(roster, 1);
    const workspace = current.workspaces[0]!;
    const other = { ...workspace, workspace_id: "other", label: "Unrelated" };
    const named = (label: string, number = 1) => ({ ...current, workspaces: [other, { ...workspace, label, number }] });
    const next = [
      named("  New\t\nMoon\u202e  "), named("   ", 9), named("/private/checkout"),
      named(workspace.workspace_id, 0), named("x".repeat(79) + "🌕"),
      { ...current, workspaces: [other] },
      // The socket and passive list can straddle a pane move.
      { ...current, panes: current.panes.map(p => ({ ...p, workspace_id: other.workspace_id })) },
      { ...current, panes: current.panes.map(p => ({ ...p, terminal_id: "reused" })) },
    ];
    const names: (string | undefined)[] = [];
    const unconfirmed: (string | undefined)[] = [];
    await discover(AbortSignal.any([owner.signal, AbortSignal.timeout(2000)]), event => {
      const pc = event.kind === "snapshot" ? event.machines[0] : event.kind === "roster" ? event.machine : undefined;
      if (!pc) return;
      names.push(pc.rows.find(r => r.paneId === "a")?.workspaceLabel);
      unconfirmed.push(pc.rows.find(r => r.paneId === "b")?.workspaceLabel);
      const update = next.shift();
      if (update) host.emit({ type: "snapshot", snapshot: update });
      else owner.abort();
    }, () => {}, undefined, { url: host.url });
    expect(names).toEqual(["Observatory", "New Moon", "Workspace 9", "Workspace 1", undefined, "x".repeat(79), undefined, undefined, undefined]);
    expect(unconfirmed).toEqual(names);
    expect(host.log.requests.filter(path => path.startsWith("GET /api/session"))).toEqual(names.map(() => "GET /api/session/passive?targets=1"));
  } finally {
    await host.close();
  }
});

test("a moved conversation takes its new workspace name and loses it on authorization failure", async () => {
  const roster = [{ pane: "a", conversation: "orbit", status: "idle" as const }];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  const moved = snapshot(roster, 1);
  moved.panes[0]!.workspace_id = "new";
  moved.workspaces.unshift({ ...moved.workspaces[0]!, workspace_id: "new", label: "Atlas" });
  const names: (string | undefined)[] = [];
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    if (names.length > 1) return Response.json({ error: { code: "token_required" } }, { status: 401 });
    if (names.length && String(input).includes("/api/session")) return Response.json({ snapshot: moved });
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  try {
    let world = emptyWorld();
    let state = "";
    await discover(AbortSignal.timeout(2000), event => {
      world = reduce(world, event).model;
      names.push(world.agents["conv:local:orbit"]?.workspaceLabel);
      if (event.kind !== "drop") host.emit({ type: "session-changed" });
    }, value => { state = value; }, undefined, { url: host.url, fetchImpl });
    expect(state).toBe("Ovis needs a token");
    expect(names).toEqual(["Observatory", "Atlas", undefined]);
    expect(world.agents["conv:local:orbit"]?.freshness).toBe("stale");
  } finally {
    await host.close();
  }
});

test("discovery extracts sanitized live snippets from agent_message or plan without extra requests", async () => {
  const roster = [{ pane: "a", conversation: "orbit", status: "working" as const }];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  const owner = new AbortController();
  const current = snapshot(roster, 1);
  const pane = current.panes[0]!;
  const next = [
    { ...pane, agent_message: "  \x1b[33mReviewing\tauth\nmiddleware\u202e  ", plan: { done: 1, total: 3, current: "Ignored" } },
    { ...pane, agent_message: "   ", plan: { done: 2, total: 4, current: "Run unit tests" } },
    { ...pane, agent_message: undefined, plan: { done: 4, total: 4, current: null } },
    { ...pane, agent_message: "a".repeat(180), plan: undefined },
    // Mismatched session occupant must not donate its snippet.
    { ...pane, agent_message: "Stale occupant text", agent_session: { ...pane.agent_session!, value: "other" } },
    pane,
  ];
  const snippets: (string | undefined)[] = [];
  try {
    let world = emptyWorld();
    await discover(AbortSignal.any([owner.signal, AbortSignal.timeout(2000)]), event => {
      world = reduce(world, event).model;
      snippets.push(world.agents["conv:local:orbit"]?.snippet);
      const update = next.shift();
      if (update) host.emit({ type: "snapshot", snapshot: { ...current, panes: [update] } });
      else owner.abort();
    }, () => {}, undefined, { url: host.url });
    expect(snippets).toEqual([
      undefined,
      "Reviewing auth middleware",
      "2/4 · Run unit tests",
      "4/4 steps",
      "a".repeat(160),
      undefined,
      undefined,
    ]);
    expect(host.log.requests.filter(path => path.startsWith("GET /api/session"))).toEqual(
      snippets.map(() => "GET /api/session/passive?targets=1"),
    );
  } finally {
    await host.close();
  }
});

test("discovery extracts live role, plan, context, model, bg tasks and informative terminal title with zero extra requests", async () => {
  const roster = [{ pane: "a", conversation: "orbit", status: "working" as const }];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  const owner = new AbortController();
  const current = snapshot(roster, 1);
  const pane = current.panes[0]!;
  const next = [
    {
      ...pane,
      label: "Auth refactor",
      agent_role: "implement" as const,
      plan: { done: 2, total: 5, current: "Wire live card" },
      context: { used: 136000, window: 200000 },
      state_labels: { "agent.model": "  \x1b[32mclaude-sonnet-4-5\x1b[0m  ", "agent.context": 12 },
      background_tasks: 2,
    },
    {
      ...pane,
      label: "Auth refactor",
      agent_role: "review" as const,
      context: { used: 12000, window: null },
      state_labels: { "agent.model": "gpt-5.4", "agent.context": 64.2 },
      terminal_title_stripped: "Auditing OAuth callback",
      background_tasks: 0,
    },
    {
      ...pane,
      label: "Auth refactor",
      terminal_title_stripped: "Auth refactor",
      terminal_title: "Should not leak when stripped matched",
    },
    {
      ...pane,
      label: "Auth refactor",
      terminal_title_stripped: "/home/ricardo/Projects/ovis",
    },
    {
      ...pane,
      label: "Auth refactor",
      terminal_title_stripped: null,
      terminal_title: "Running integration suite",
    },
    // Mismatched session occupant must not donate any live metadata.
    {
      ...pane,
      agent_role: "explore" as const,
      plan: { done: 1, total: 2, current: "Leaked" },
      context: { used: 50000, window: 100000 },
      state_labels: { "agent.model": "secret-model", "agent.context": 50 },
      background_tasks: 3,
      terminal_title_stripped: "Leaked title",
      agent_session: { ...pane.agent_session!, value: "other" },
    },
  ];
  const observed: (AgentRecord | undefined)[] = [];
  try {
    let world = emptyWorld();
    await discover(AbortSignal.any([owner.signal, AbortSignal.timeout(2000)]), event => {
      world = reduce(world, event).model;
      observed.push(world.agents["conv:local:orbit"]);
      const update = next.shift();
      if (update) host.emit({ type: "snapshot", snapshot: { ...current, panes: [update] } });
      else owner.abort();
    }, () => {}, undefined, { url: host.url });
    expect(observed[1]).toMatchObject({
      agentRole: "implement",
      plan: { done: 2, total: 5, current: "Wire live card" },
      snippet: "2/5 · Wire live card",
      contextPercent: 68,
      modelLabel: "claude-sonnet-4-5",
      backgroundTasks: 2,
    });
    expect(observed[2]).toMatchObject({
      agentRole: "review",
      contextPercent: 64,
      modelLabel: "gpt-5.4",
      snippet: "Auditing OAuth callback",
    });
    expect(observed[2]).not.toHaveProperty("backgroundTasks");
    expect(observed[3]).not.toHaveProperty("snippet");
    expect(observed[4]).not.toHaveProperty("snippet");
    expect(observed[5]?.snippet).toBe("Running integration suite");
    for (const field of ["agentRole", "plan", "contextPercent", "modelLabel", "backgroundTasks", "snippet"] as const) {
      expect(observed[6]).not.toHaveProperty(field);
    }
    expect(host.log.requests.filter(path => path.startsWith("GET /api/session"))).toEqual(
      observed.map(() => "GET /api/session/passive?targets=1"),
    );
  } finally {
    await host.close();
  }
});

test("a roster change retains helper links, finish epoch and the hub status clock", async () => {
  const host = await startFakeOvis({ runtime: "hc", steps: [
    { at_ms: 0, roster: [{ pane: "a", conversation: "orbit", status: "idle" }] },
    { at_ms: 1, roster: [{ pane: "a", conversation: "orbit", status: "done", finish_id: 7, changed_at: 1234 },
      { pane: "b", conversation: "lunar", status: "working", parent_pane_id: "a" }] },
  ] });
  const root = await mkdtemp(join(tmpdir(), "world-test-"));
  const owner = new AbortController();
  try {
    await Bun.write(join(root, "ovis-world/config.json"), JSON.stringify({ url: host.url }));
    let world = emptyWorld();
    await discover(AbortSignal.any([owner.signal, AbortSignal.timeout(2000)]), event => {
      world = reduce(world, event).model;
      const count = Object.keys(world.agents).length;
      if (count === 1) host.advance(1);
      if (count === 2) owner.abort();
    }, () => {}, { XDG_CONFIG_HOME: root });
    expect(world.agents["conv:local:orbit"]).toMatchObject({ finish: { id: 7, epoch: "shift" },
      helpers: ["conv:local:lunar"], changedAt: 1234 });
  } finally {
    await host.close();
    await rm(root, { recursive: true });
  }
});

test("an already presented finish never flashes as new on startup", async () => {
  const host = await startFakeOvis("night-shift", {
    finishes: [{ pc: "local", pane: "p3", epoch: "shift", id: 1 }],
  });
  const owner = new AbortController();
  try {
    let world = emptyWorld();
    const states: string[] = [];
    await discover(AbortSignal.any([owner.signal, AbortSignal.timeout(2000)]), event => {
      world = reduce(world, event).model;
      const agent = world.agents["conv:local:solar"];
      if (agent) {
        states.push(agent.attention);
        owner.abort();
      }
    }, () => {}, undefined, { url: host.url });
    expect(states).toEqual(["idle"]);
    expect(host.log.seen).toEqual([]);
  } finally {
    await host.close();
  }
});

test("discovery probes speech support once per connection without calling POST /api/speech", async () => {
  for (const speech of [true, false]) {
    const host = await startFakeOvis("night-shift", { speech });
    const owner = new AbortController();
    try {
      let world = emptyWorld();
      await discover(AbortSignal.any([owner.signal, AbortSignal.timeout(2000)]), event => {
        world = reduce(world, event).model;
        if (world.agents["conv:local:solar"]) owner.abort();
      }, () => {}, undefined, { url: host.url });
      expect(world.agents["conv:local:solar"]?.capabilities.speak).toBe(speech);
      expect(host.log.requests.filter(r => r === "GET /api/speech")).toHaveLength(1);
      expect(host.log.requests.some(r => r.startsWith("POST /api/speech"))).toBeFalse();
    } finally {
      await host.close();
    }
  }
});

test("probeSpeech accepts 200, 204 and 405 allowing POST and rejects 404, 501, non-POST 405 and errors", async () => {
  const cases: [() => Promise<Response>, boolean][] = [
    [async () => new Response(null, { status: 200 }), true],
    [async () => new Response(null, { status: 204 }), true],
    [async () => new Response(null, { status: 405, headers: { allow: "OPTIONS, POST" } }), true],
    [async () => new Response(null, { status: 405, headers: { allow: "GET, HEAD" } }), false],
    [async () => new Response(null, { status: 404 }), false],
    [async () => new Response(null, { status: 501 }), false],
    [async () => { throw new Error("offline"); }, false],
  ];
  for (const [respond, expected] of cases) {
    const fetchImpl = Object.assign(() => respond(), { preconnect: fetch.preconnect });
    const transport = createHttpTransport({ url: "http://127.0.0.1:1", fetchImpl });
    expect(await probeSpeech(transport, AbortSignal.timeout(1000))).toBe(expected);
  }
});

test("configured SDK discovery observes the roster and rebuilds after an event socket drop", async () => {
  const host = await startFakeOvis("reconnect", { requireToken: true });
  const root = await mkdtemp(join(tmpdir(), "world-test-"));
  const owner = new AbortController();
  try {
    await Bun.write(join(root, "ovis-world/config.json"), JSON.stringify({ url: host.url, token_env: "OVIS_TOKEN" }));
    let world = emptyWorld();
    const transitions: string[] = [];
    const watching = discover(owner.signal, event => {
      world = reduce(world, event).model;
      const state = world.agents["conv:local:orbit"]?.freshness ?? "missing";
      if (transitions.at(-1) !== state) transitions.push(state);
    }, () => {},
      { XDG_CONFIG_HOME: root, OVIS_TOKEN: host.token });
    const agent = () => world.agents["conv:local:orbit"];
    async function waitFor(value: "working" | "stale" | "done") {
      const field = value === "stale" ? "freshness" : "attention";
      for (let i = 0; i < 200 && agent()?.[field] !== value; i++) await Bun.sleep(10);
      expect(agent()?.[field]).toBe(value);
    }
    await waitFor("working");
    host.advance(150);
    await waitFor("stale");
    await waitFor("done");
    owner.abort();
    await watching;
    expect(transitions.slice(transitions.indexOf("live"))).toEqual(["live", "stale", "live"]);
    expect(host.log.requests).toContain("GET /api/machines");
    expect(host.log.requests.every(path => path.startsWith("GET "))).toBe(true);
    expect(host.log.frames.map(f => f.type === "role" && f.mode)).toEqual(["observe", "observe"]);
  } finally {
    owner.abort();
    await host.close();
    await rm(root, { recursive: true });
  }
});
