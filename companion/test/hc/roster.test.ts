import { expect, test } from "bun:test";
import { HcRoster, type Terminal } from "../../src/hc/roster";
import { discoverHc } from "../../src/hc/discovery";
import { fakeHc, frame, rpc } from "../fake-hc";
import { until } from "../voice/fake-engine";
import { agentKind } from "../../src/hc/agents";
import { readRooms } from "../../src/hc/rooms";
import { emptyWorld, reduce, type WorldEvent } from "../../src/model";

export const agent = (address: string, fields: Partial<Terminal> = {}): Terminal => ({
  address, state: "live", created_ms: 123, cwd: "/private/projects/orchard", argv: ["claude"],
  foreground: { name: "claude", argv: ["claude"], cwd: "/private/projects/orchard" },
  status: { app: "claude-code", state: "working" }, turn: 3, ...fields,
});

function setup(id = "local") {
  const events: WorldEvent[] = [];
  let world = emptyWorld();
  const roster = new HcRoster(id, "Scratch", event => {
    events.push(event);
    world = reduce(world, event).model;
  });
  return { roster, events, world: () => world,
    publish: (event: WorldEvent) => { world = reduce(world, event).model; } };
}
const event = (seq: number, type: string, terminal: string, data: unknown) => ({ seq, type, terminal, data });

test("agent recognition uses known app, foreground command, then a reporting fallback", () => {
  expect(agentKind(agent("t1", { status: { app: "antigravity", state: "idle" } }))).toBe("agy");
  expect(agentKind(agent("t1", { foreground: { name: "node", argv: ["C:\\tools\\pi.exe"] },
    status: { app: "custom", state: "idle" } }))).toBe("pi");
  expect(agentKind(agent("t1", { foreground: null, argv: ["bash"], status: { app: "custom", state: "idle" } }))).toBe("custom");
  expect(agentKind(agent("t1", { foreground: null, argv: ["bash"], status: { state: "idle" } }))).toBe("agent");
  expect(agentKind(agent("t1", { foreground: { name: "bash", argv: ["bash"] }, status: null }))).toBeNull();
});

test("seats interpreter-launched agents without treating runtime arguments as scripts", () => {
  const { roster, world } = setup();
  const commands = [
    ["node", "/home/u/npm/node_modules/.bin/letta", "--backend", "local"],
    ["bun", "run", "/home/u/bin/pi"],
    ["python3.12", "/home/u/bin/hermes"],
    ["node", "-e", "letta"],
    ["node", "--require", "/home/u/bin/pi", "other.js"],
  ];
  roster.start({ seq: 0, terminals: commands.map((argv, i) => agent(`t${i + 1}`, {
    argv: ["bash"], status: null, foreground: { name: argv[0]!, argv },
  })) }, []);
  expect(Object.values(world().agents).map(a => [a.paneId, a.agentKind])).toEqual([
    ["t1", "letta"], ["t2", "pi"], ["t3", "hermes"],
  ]);
});

test("a cleared report does not seat the shell, during updates or on startup", () => {
  const { roster, world } = setup();
  const shell = agent("t7", { argv: ["bash"], foreground: { name: "bash", argv: ["bash"] },
    status: { state: "working" }, reported: true });
  const cleared = { status: null, records: {}, reported: true };
  roster.start({ seq: 0, terminals: [shell, { ...shell, ...cleared, address: "t8" }] }, []);
  expect(Object.keys(world().agents)).toEqual(["conv:local:t7"]);
  roster.apply(event(1, "status", "t7", cleared));
  expect(world().agents).toEqual({});
});

test("keeps native addresses distinct, publishes path-free rows and no unmigrated capabilities", () => {
  const { roster, events, world } = setup("ssh-box");
  roster.start({ seq: 5, terminals: [agent("t7"), agent("rohan/t7", { status: { state: "error", app: "codex" } }),
    agent("t8", { status: null, foreground: { name: "sleep", argv: ["sleep"] } }), agent("t9", { state: "finished" })] },
  [{ name: "rohan", state: "connected" }]);
  expect(roster.terminal("ssh-box", "t7")?.address).toBe("t7");
  expect(roster.terminal("hc:rohan", "t7")?.address).toBe("rohan/t7");
  expect(Object.keys(world().agents)).toEqual(["conv:ssh-box:t7", "conv:hc:rohan:t7"]);
  expect(world().agents["conv:hc:rohan:t7"]).toMatchObject({ terminalId: "t7:123", workspaceLabel: "orchard", attention: "blocked",
    finish: { epoch: "123", id: 3 }, target: { binding: "t7:123" } });
  expect(world().agents["conv:hc:rohan:t7"]!.capabilities).toEqual({ view: true, send: false, seen: true, reply_final: true, speak: false, dictate: false });
  expect(world().machines["hc:rohan"]?.drive).toBeTrue();
  expect(JSON.stringify(events)).not.toContain("/private");
  roster.apply(event(6, "size", "rohan/t7", { cols: 90, rows: 20 }));
  roster.apply(event(7, "status", "rohan/t7", { status: { state: "error", app: "codex" } }));
  expect(events).toHaveLength(1);
  roster.apply(event(8, "status", "rohan/t7", { status: { state: "done", app: "codex" } }));
  expect(events.at(-1)).toMatchObject({ kind: "roster", machine: { id: "hc:rohan" } });
});

test("publish machine names separately from World IDs without changing hc routing", () => {
  let world = emptyWorld();
  const roster = new HcRoster("local", "local", event => { world = reduce(world, event).model; });
  roster.start({ seq: 0, terminals: [agent("t7"), agent("vps/t7"), agent("local/t7")] },
    ["vps", "local"].map(name => ({ name, state: "connected" })));
  expect(Object.values(world.machines).map(({ id, name }) => [id, name])).toEqual([
    ["hc:local", "local"], ["hc:vps", "vps"], ["hc:hc:local", "local"],
  ]);
  expect(roster.terminal("hc:local", "t7")?.address).toBe("t7");
  expect(roster.terminal("hc:vps", "t7")?.address).toBe("vps/t7");
  expect(roster.terminal("hc:hc:local", "t7")?.address).toBe("local/t7");
});

test("publishes safe pane titles and tab names from the machine's Herdr layout", () => {
  const { roster, world } = setup();
  const pane = (terminal: string, title?: string) => ({ type: "block", title, content: { terminal } });
  const doc = readRooms({ spaces: [{ id: "garden", tabs: [
    { id: "split", name: "Shared tab", root: { type: "row", children: [
      pane("t1", "Clock repair"), pane("t2", " "), pane("t3"), pane("t4", "/private/path"), pane("t5", "t5"), pane("t6", "local"),
    ] } },
    { id: "solo", name: "Solo tab", root: pane("t7") },
    { id: "named-solo", name: "Other tab", root: pane("t8", "Named pane") },
  ] }] });
  const onSplit = { "herdr.tab": "split" };
  roster.start({ seq: 0, terminals: [agent("t1", { labels: onSplit }), agent("t2", { labels: onSplit }),
    ...[3, 4, 5, 6, 7, 8].map(n => agent(`t${n}`)), agent("rohan/t1"),
  ] }, [{ name: "rohan", state: "connected" }], new Map([[undefined, doc]]));
  const name = (id: number) => world().agents[`conv:local:t${id}`]?.paneName;
  expect([name(1), name(2), name(7), name(8)]).toEqual(["Clock repair", "Shared tab", "Solo tab", "Named pane"]);
  for (const id of [3, 4, 5, 6]) expect(name(id)).toBeUndefined();
  expect(world().agents["conv:hc:rohan:t1"]?.paneName).toBeUndefined();
});

test("turn events update the finish without changing the terminal lifecycle", () => {
  const { roster, world } = setup();
  roster.start({ seq: 0, terminals: [agent("t7")] }, []);
  roster.apply(event(1, "turn", "t7", { turn: 4, state: "done" }));
  expect(roster.terminal("local", "t7")?.state).toBe("live");
  expect(world().agents["conv:local:t7"]).toMatchObject({ freshness: "live", finish: { id: 4 } });
});

test("publish one finish on the turn event, and keep local marks scoped to its instance and machine", () => {
  const { roster, world, publish } = setup();
  const get = (machine = "local") => world().agents[`conv:${machine}:t7`]!;
  roster.start({ seq: 0, terminals: [agent("t7"), agent("rohan/t7", { status: { state: "done" } })] },
    [{ name: "rohan", state: "connected" }]);
  roster.apply(event(1, "status", "t7", { status: { state: "done" } }));
  expect(get().attention).not.toBe("done");
  roster.apply(event(2, "turn", "t7", { turn: 4 }));
  expect(get()).toMatchObject({ attention: "done", finish: { id: 4 } });
  publish({ kind: "seen", at: 0, finishes: [get("hc:rohan").finish!] });
  expect(get().attention).toBe("done");
  publish({ kind: "seen", at: 0, finishes: [get().finish!] });
  expect(get()).toMatchObject({ attention: "idle", finishSeen: true });
  roster.apply(event(3, "labels", "t7", { labels: { "herdr.seen": "4" } }));
  roster.missed({ seq: 4, terminals: [agent("t7", { turn: 4, status: { state: "idle" } })] });
  expect(get()).toMatchObject({ attention: "idle", finishSeen: true });
  roster.apply(event(5, "status", "t7", { status: { state: "working" } }));
  roster.apply(event(6, "status", "t7", { status: { state: "idle" } }));
  expect(get().attention).not.toBe("done");
  roster.apply(event(7, "turn", "t7", { turn: 5 }));
  expect(get()).toMatchObject({ attention: "done", finish: { id: 5 } });
  roster.apply(event(8, "labels", "t7", { labels: { "herdr.seen": "5" } }));
  expect(get().attention).toBe("idle");
  roster.apply(event(9, "labels", "t7", { labels: {} }));
  expect(get().attention).toBe("done");
  roster.apply(event(10, "restarted", "t7", agent("t7", { created_ms: 987, status: { state: "done" } })));
  expect(get()).toMatchObject({ attention: "done", terminalId: "t7:987" });
});

test("replaces on missed and repeated created; ignores stale sequence values", () => {
  const { roster, events, world } = setup();
  roster.start({ seq: 10, terminals: [agent("t1")] }, []);
  roster.missed({ seq: 12, terminals: [agent("t2")] });
  expect(Object.keys(world().agents)).toEqual(["conv:local:t2"]);
  roster.apply(event(12, "created", "t3", agent("t3")));
  roster.missed({ seq: 11, terminals: [] });
  expect(events).toHaveLength(2);
  roster.apply(event(13, "created", "t2", agent("t2", { created_ms: 999 })));
  expect(world().agents["conv:local:t2"]?.terminalId).toBe("t2:999");
  roster.start({ seq: 0, terminals: [agent("t2")] }, []);
  roster.apply(event(1, "finished", "t2", { finished_ms: 1200 }));
  expect(Object.keys(world().agents)).toEqual([]);
  expect(events.some(e => e.kind === "dismiss")).toBe(true);
});

test("forgetting a machine removes its floor and desks even after line loss", () => {
  const { roster, world } = setup();
  const names = ["rohan", "gondor", "shire"];
  roster.start({ seq: 0, terminals: [agent("t7"), ...names.map(name => agent(`${name}/t7`))] },
    names.map(name => ({ name, state: "connected" })));
  const shire = { name: "shire", state: "unreachable" };
  roster.updateMachines([{ name: "rohan", state: "unreachable" }, { name: "gondor", state: "connected" }, shire]);
  roster.apply(event(1, "removed", "rohan/t7", {}));
  expect(world().agents["conv:hc:rohan:t7"]?.freshness).toBe("stale");
  roster.updateMachines([shire]);
  roster.apply(event(2, "removed", "gondor/t7", {}));
  roster.apply(event(3, "created", "gondor/t8", agent("gondor/t8")));
  expect(Object.keys(world().agents)).toEqual(["conv:local:t7", "conv:hc:shire:t7"]);
  expect(Object.keys(world().machines)).toEqual(["local", "hc:shire"]);
  expect(world().agents["conv:hc:shire:t7"]?.freshness).toBe("stale");
});

test("distinguishes a disconnected machine and lost program from an exit", () => {
  const { roster, events, world } = setup();
  roster.start({ seq: 0, terminals: [agent("t7"), agent("rohan/t7")] }, [{ name: "rohan", state: "connected" }]);
  roster.updateMachines([{ name: "rohan", state: "unreachable" }]);
  roster.apply(event(1, "removed", "rohan/t7", {}));
  expect(world().agents["conv:hc:rohan:t7"]?.freshness).toBe("stale");
  expect(events.some(e => e.kind === "dismiss")).toBe(false);
  roster.missed({ seq: 1, terminals: [agent("t7", { turn: 4 })] });
  expect(world().machines["hc:rohan"]).toMatchObject({ state: "disconnected", freshness: "stale" });
  expect(world().agents["conv:hc:rohan:t7"]).toMatchObject({ freshness: "stale", target: null });
  roster.apply(event(2, "lost", "t7", { reason: "holder_lost" }));
  roster.apply(event(3, "status", "t7", { status: { state: "idle" } }));
  expect(roster.terminal("local", "t7")).toBeUndefined();
  expect(world().agents["conv:local:t7"]?.target).toBeNull();
  roster.apply(event(4, "restarted", "t7", agent("t7")));
  expect(world().agents["conv:local:t7"]?.freshness).toBe("live");
  roster.apply(event(5, "finished", "t7", { finished_ms: 500 }));
  expect(world().agents["conv:local:t7"]).toBeUndefined();
});

const shell = (address: string, parent: string) => agent(address, { parent, status: null, argv: ["sh"], foreground: null });

test("helpers follow same-machine shell ancestry to the nearest agent and share the lead's room", () => {
  const { roster, world } = setup();
  const room = (id: string) => ({ "herdr.space": id });
  roster.start({ seq: 0, terminals: [
    agent("t7", { labels: room("local") }), agent("rohan/t7", { labels: room("remote") }),
    shell("rohan/t8", "t7"), shell("rohan/t9", "rohan/t8"),
    agent("rohan/t10", { parent: "t9", labels: room("child") }),
    agent("rohan/t11", { parent: "rohan/t10", labels: room("grandchild") }),
    agent("t12", { parent: "rohan/t7", labels: room("local") }),
    shell("rohan/t13", "t14"), shell("rohan/t14", "rohan/t13"), agent("rohan/t15", { parent: "t13" }),
  ] }, [{ name: "rohan", state: "connected" }]);
  const get = (id: string) => world().agents[`conv:${id}`];
  expect(get("hc:rohan:t10")).toMatchObject({ parentKey: "conv:hc:rohan:t7", workspaceId: "space:remote", workspaceLabel: "orchard" });
  expect(get("hc:rohan:t11")).toMatchObject({ parentKey: "conv:hc:rohan:t10", workspaceId: "space:remote" });
  expect(get("hc:rohan:t7")?.helpers).toEqual(["conv:hc:rohan:t10"]);
  expect(get("local:t7")?.helpers).toEqual([]);
  expect(get("local:t12")?.parentKey).toBeNull();
  expect(get("hc:rohan:t15")?.parentKey).toBeNull();
  roster.apply(event(1, "removed", "rohan/t7", {}));
  expect(get("hc:rohan:t10")).toMatchObject({ parentKey: null, workspaceId: "space:child" });
  expect(get("hc:rohan:t11")).toMatchObject({ parentKey: "conv:hc:rohan:t10", workspaceId: "space:child" });
});

const rest = { name: "bash", argv: ["/bin/bash", "/home/test/alma-rest.sh"] };

test("Alma rest keeps the last harness and stays idle even if there is an unseen turn", () => {
  const { roster, events, world } = setup();
  roster.start({ seq: 0, terminals: [agent("t1"),
    shell("t2", "t9"), agent("t3", { cwd: "/other", status: { state: "sleeping" }, foreground: null }),
  ] }, []);
  expect(world().agents["conv:local:t3"]).toMatchObject({ resting: true, agentKind: "agent", attention: "idle" });
  roster.apply(event(1, "foreground", "t1", rest));
  roster.apply(event(2, "status", "t1", { status: null }));
  roster.apply(event(3, "labels", "t1", { labels: { "herdr.seen": "0" } }));
  roster.apply(event(4, "foreground", "t2", rest));
  expect(world().agents["conv:local:t1"]).toMatchObject({ resting: true, agentKind: "claude", attention: "idle", snippet: "Sleeping" });
  expect(world().agents["conv:local:t2"]).toMatchObject({ resting: true, agentKind: "agent", attention: "idle" });
  expect(events.some(e => e.kind === "dismiss")).toBe(false);
  roster.apply(event(5, "foreground", "t1", { name: "claude", argv: ["claude"] }));
  roster.apply(event(6, "status", "t1", { status: { app: "claude", state: "idle", msg: "Awake" } }));
  expect(world().agents["conv:local:t1"]).toMatchObject({ agentKind: "claude", attention: "done", snippet: "Awake" });
  expect(world().agents["conv:local:t1"]?.resting).toBeUndefined();
  roster.apply(event(7, "restarted", "t1", agent("t1", { created_ms: 500, status: null, foreground: rest })));
  expect(world().agents["conv:local:t1"]?.agentKind).toBe("agent");
});

test("projects only supported labels and replaces metadata and snippet on updates", () => {
  const { roster, events, world } = setup();
  roster.start({ seq: 0, terminals: [agent("t7", {
    title: "terminal title", status: { app: "claude", state: "idle", msg: "\x1b[31mSummarizing", title: "status title" },
    labels: { "agent.model": "Sonnet", "agent.context": "42.5", "agent.effort": "high\npriority", "agent.quota": "1h", "herdr.seen": "0", other: "/private/secret" },
  })] }, []);
  const get = () => world().agents["conv:local:t7"]!;
  expect(get()).toMatchObject({ modelLabel: "Sonnet", contextPercent: 43, effort: "high priority", quota: "1h", snippet: "Summarizing", attention: "done" });
  expect(JSON.stringify(events)).not.toContain("/private/secret");
  roster.apply(event(1, "labels", "t7", { labels: { "agent.quota": "\x1b[31m 2h\n" + "x".repeat(40) } }));
  expect(get().quota).toBe("2h " + "x".repeat(29));
  roster.apply(event(2, "labels", "t7", { labels: { "agent.context": "101", "agent.quota": "\u202e \t", "herdr.seen": "3" } }));
  expect(get()).not.toHaveProperty("modelLabel");
  expect(get()).not.toHaveProperty("contextPercent");
  expect(get()).not.toHaveProperty("effort");
  expect(get()).not.toHaveProperty("quota");
  expect(get().attention).toBe("idle");
  roster.apply(event(3, "status", "t7", { status: { state: "idle", title: "status title" } }));
  expect(get().snippet).toBe("status title");
  roster.apply(event(4, "status", "t7", { status: null }));
  expect(get().snippet).toBe("terminal title");
});

test("agent display labels omit account identifiers and credentials before clipping", () => {
  const { roster, world } = setup();
  roster.start({ seq: 0, terminals: [agent("t7", { labels: {
    "agent.model": "person\u202e@example.com",
    "agent.effort": "prefix ".repeat(5) + "sk-EXAMPLE",
    "agent.quota": "5h left (person@example.com)",
  } })] }, []);
  const record = world().agents["conv:local:t7"]!;
  for (const field of ["quota", "modelLabel", "effort"]) expect(record).not.toHaveProperty(field);
});

test("account names and structured metadata never enter display labels", () => {
  const { roster, world } = setup();
  roster.start({ seq: 0, terminals: [agent("t7", { labels: {
    "agent.model": "account name: orchard-team",
    "agent.effort": "{\"account\":\"orchard-team\"}",
    "agent.quota": "5h left (account: orchard-team)",
  } })] }, []);
  const get = () => world().agents["conv:local:t7"]!;
  expect(get()).not.toHaveProperty("modelLabel");
  expect(get()).not.toHaveProperty("effort");
  expect(get()).not.toHaveProperty("quota");
  roster.apply(event(1, "labels", "t7", { labels: {
    "agent.model": "accountId=orchard",
    "agent.effort": "5h {\"left\":5,\"account\":\"orchard-team\"}",
    "agent.quota": "5h left (accountName: orchard)",
  } }));
  for (const field of ["quota", "modelLabel", "effort"]) expect(get()).not.toHaveProperty(field);
});

const garden = (name: string) => ({ spaces: [{ id: "garden", name, tabs: [{ id: "tab-garden", root: {
  type: "row", children: ["t7", "t8"].map(terminal => ({ type: "block", content: { terminal } })),
} }] }] });

test("read-only discovery keeps the document room when a connected machine is renamed", async () => {
  let name = "rohan";
  const hc = await fakeHc({ terminals: [agent("rohan/t7")], onCall({ method, id, params }, peer) {
    if (method === "machine.list") peer.write(rpc(id, { machines: [{ name, state: "connected" }] }));
    else if (method === "doc.get") peer.write(rpc(id, { value: (params as { on?: string }).on === name ? garden("Garden") : null }));
    else return;
    return true;
  } });
  const owner = new AbortController();
  let world = emptyWorld();
  const task = discoverHc(() => ({ kind: "socket", path: hc.path }), owner.signal, event => {
    world = reduce(world, event).model;
  }, () => {});
  const send = (seq: number, type: string, terminal: string, data = {}) => {
    hc.notify({ method: "event", params: event(seq, type, terminal, data) });
  };
  try {
    await until(() => world.agents["conv:hc:rohan:t7"]);
    expect(world.agents["conv:hc:rohan:t7"]?.workspaceLabel).toBe("Garden");
    name = "mark";
    send(1, "removed", "rohan/t7");
    send(2, "created", "mark/t7", agent("mark/t7"));
    // Another machine refresh under the same name must not read its document again.
    send(3, "removed", "mark/t8");
    send(4, "created", "mark/t9", agent("mark/t9"));
    await until(() => world.agents["conv:hc:mark:t9"]);
    expect(world.agents["conv:hc:mark:t7"]?.workspaceLabel).toBe("Garden");
    expect(world.agents["conv:hc:rohan:t7"]).toBeUndefined();
    expect(hc.calls.filter(call => call.method === "doc.get").map(call => call.params)).toEqual([
      { name: "herdr-app" }, { name: "herdr-app", on: "rohan" }, { name: "herdr-app", on: "mark" },
    ]);
  } finally {
    owner.abort();
    await task;
    await hc.close();
  }
});

test("read-only grouping reads once at connect, on matching remote doc changes and after missed", async () => {
  const terminals = [agent("t7"), agent("t8"), agent("rohan/t7", { cwd: "", labels: { "herdr.space": "fallback" } }),
    agent("rohan/t9", { labels: { "herdr.tab": "tab-garden" } })];
  const machines = [{ name: "rohan", state: "connected" }, { name: "shire", state: "unreachable" }];
  const docs = new Map<string | undefined, unknown>([[undefined, garden("Garden")], ["rohan", garden("Remote")]]);
  let failRemote = false;
  const hc = await fakeHc({ terminals, machines, onCall({ method, id, params }, peer) {
    if (method !== "doc.get") return;
    const { on } = params as { on?: string };
    peer.write(failRemote && on ? frame(0, 0, JSON.stringify({ id, error: { code: -32000 } }))
      : rpc(id, { value: docs.get(on), version: 1 }));
    return true;
  } });
  const owner = new AbortController();
  let state: string | undefined, world = emptyWorld();
  const seen: WorldEvent[] = [];
  const task = discoverHc(() => ({ kind: "socket", path: hc.path }), owner.signal, event => {
    seen.push(event);
    world = reduce(world, event).model;
  }, value => { state = value; });
  const label = (pane: string) => world.agents[`conv:${pane}`]?.workspaceLabel;
  const docEvent = (seq: number, name: string) => hc.notify({ method: "event", params: { seq, type: "doc", data: { name, machine: "rohan" } } });
  const reads = () => hc.calls.filter(call => call.method === "doc.get").map(call => call.params);
  const local = { name: "herdr-app" }, remote = { ...local, on: "rohan" };
  try {
    await until(() => state === "connected");
    expect(reads()).toEqual([local, remote]);
    expect([label("local:t7"), label("local:t8"), label("hc:rohan:t7"), label("hc:rohan:t9")])
      .toEqual(["Garden", "Garden", "Remote", "Remote"]);
    docs.set("rohan", garden("Remote renamed"));
    docEvent(1, "other-app");
    docEvent(2, "herdr-app");
    await until(() => label("hc:rohan:t9") === "Remote renamed");
    expect(reads()).toEqual([local, remote, remote]);
    expect(label("local:t7")).toBe("Garden");
    failRemote = true;
    docEvent(3, "herdr-app");
    await until(() => label("hc:rohan:t7") === "fallback");
    expect(label("hc:rohan:t9")).toBe("orchard");
    failRemote = false;
    docs.set(undefined, garden("Local after missed"));
    docs.set("rohan", { spaces: "unrecognized" });
    hc.notify({ method: "missed", params: { seq: 4, terminals } });
    await until(() => label("local:t7") === "Local after missed");
    expect(label("hc:rohan:t7")).toBe("fallback");
    expect(reads()).toEqual([local, remote, remote, remote, local, remote]);
    expect(seen.at(-1)?.kind).toBe("snapshot");
    expect(hc.calls.map(call => call.method)).toEqual([
      "hello", "events.subscribe", "machine.list", "doc.get", "doc.get", "doc.get", "doc.get", "machine.list", "doc.get", "doc.get",
    ]);
  } finally {
    owner.abort();
    await task;
    await hc.close();
  }
});
