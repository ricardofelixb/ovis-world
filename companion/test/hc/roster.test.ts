import { expect, test } from "bun:test";
import { HcRoster, type Terminal } from "../../src/hc/roster";
import { agentKind } from "../../src/hc/agents";
import { emptyWorld, reduce, type OvisEvent } from "../../src/model";

export const agent = (address: string, fields: Partial<Terminal> = {}): Terminal => ({
  address, state: "live", created_ms: 123, cwd: "/private/projects/orchard", argv: ["claude"],
  foreground: { name: "claude", argv: ["claude"], cwd: "/private/projects/orchard" },
  status: { app: "claude-code", state: "working" }, turn: 3, ...fields,
});

function setup(id = "local") {
  const events: OvisEvent[] = [];
  let world = emptyWorld();
  const roster = new HcRoster(id, "Scratch", event => {
    events.push(event);
    world = reduce(world, event, { readOnly: true }).model;
  });
  return { roster, events, world: () => world };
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
  expect(roster.terminal("rohan", "t7")?.address).toBe("rohan/t7");
  expect(Object.keys(world().agents)).toEqual(["conv:ssh-box:t7", "conv:rohan:t7"]);
  expect(world().agents["conv:rohan:t7"]).toMatchObject({ terminalId: "t7:123", workspaceLabel: "orchard", attention: "blocked",
    finish: { epoch: "123", id: 3 }, target: { binding: "t7:123" } });
  expect(Object.values(world().agents["conv:rohan:t7"]!.capabilities).every(flag => !flag)).toBe(true);
  expect(JSON.stringify(events)).not.toContain("/private");
  roster.apply(event(6, "size", "rohan/t7", { cols: 90, rows: 20 }));
  roster.apply(event(7, "status", "rohan/t7", { status: { state: "error", app: "codex" } }));
  expect(events).toHaveLength(1);
  roster.apply(event(8, "status", "rohan/t7", { status: { state: "done", app: "codex" } }));
  expect(events.at(-1)).toMatchObject({ kind: "roster", machine: { id: "rohan" } });
});

test("turn events update the finish without changing the terminal lifecycle", () => {
  const { roster, world } = setup();
  roster.start({ seq: 0, terminals: [agent("t7")] }, []);
  roster.apply(event(1, "turn", "t7", { turn: 4, state: "done" }));
  expect(roster.terminal("local", "t7")?.state).toBe("live");
  expect(world().agents["conv:local:t7"]).toMatchObject({ freshness: "live", finish: { id: 4 } });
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
  expect(world().agents["conv:rohan:t7"]?.freshness).toBe("stale");
  roster.updateMachines([shire]);
  roster.apply(event(2, "removed", "gondor/t7", {}));
  roster.apply(event(3, "created", "gondor/t8", agent("gondor/t8")));
  expect(Object.keys(world().agents)).toEqual(["conv:local:t7", "conv:shire:t7"]);
  expect(Object.keys(world().machines)).toEqual(["local", "shire"]);
  expect(world().agents["conv:shire:t7"]?.freshness).toBe("stale");
});

test("distinguishes a disconnected machine and lost program from an exit", () => {
  const { roster, events, world } = setup();
  roster.start({ seq: 0, terminals: [agent("t7"), agent("rohan/t7")] }, [{ name: "rohan", state: "connected" }]);
  roster.updateMachines([{ name: "rohan", state: "unreachable" }]);
  roster.apply(event(1, "removed", "rohan/t7", {}));
  expect(world().agents["conv:rohan:t7"]?.freshness).toBe("stale");
  expect(events.some(e => e.kind === "dismiss")).toBe(false);
  roster.apply(event(2, "lost", "t7", { reason: "holder_lost" }));
  roster.apply(event(3, "status", "t7", { status: { state: "idle" } }));
  expect(roster.terminal("local", "t7")).toBeUndefined();
  expect(world().agents["conv:local:t7"]?.target).toBeNull();
  roster.apply(event(4, "restarted", "t7", agent("t7")));
  expect(world().agents["conv:local:t7"]?.freshness).toBe("live");
  roster.apply(event(5, "finished", "t7", { finished_ms: 500 }));
  expect(world().agents["conv:local:t7"]).toBeUndefined();
});
