import { expect, spyOn, test } from "bun:test";
import * as ghostty from "../../src/ovis/ghostty";
import { deskCard } from "../../src/ipc/card";
import { emptyWorld, reduce } from "../../src/model";
import { sessionBinding } from "../../src/ovis/protocol";
import { focusedTerminal } from "../../src/terminal/focus";
import type { NativeEnter } from "../../src/terminal/input";
import { startFakeOvis } from "../fake-ovis";
import { replayBlocks } from "../fake-ovis/terminal";
import { snapshot } from "../fake-ovis/scenario";
import { machine, row } from "../model/roster";
import { dark, device, light } from "./theme-fixture";

async function until(done: () => boolean) {
  const end = performance.now() + 1800;
  while (!done() && performance.now() < end) await Bun.sleep(5);
  expect(done()).toBeTrue();
}

const pane_id = "p1";
type SetupStep = Parameters<typeof startFakeOvis>[0] extends string | infer S ? S extends { steps: infer T } ? T : never : never;
async function setup({ confirmed = true, manual, runtime = "hc", manualReceipt, silentAttach, fetchImpl, steps, geometry, replay,
  liveGrid, manualGeometry, terminalMirror }: {
  liveGrid?: { cols: number; rows: number }; manualGeometry?: boolean; terminalMirror?: boolean;
  confirmed?: boolean; manual?: boolean; runtime?: "hc" | "pty-cli"; manualReceipt?: boolean; silentAttach?: boolean;
  fetchImpl?: typeof fetch; steps?: SetupStep; geometry?: { cols: number; rows: number; fixed?: boolean };
  replay?: Awaited<ReturnType<typeof replayBlocks>>;
} = {}) {
  const first = { pane: pane_id, conversation: "orbit", confirmed, status: "idle" as const };
  const host = await startFakeOvis({ runtime, steps: steps ?? [
    { at_ms: 0, roster: [first] }, { at_ms: 1, prompt: { pane: pane_id, question: "Allow?" } },
    { at_ms: 2, roster: [{ ...first, conversation: "replacement" }] },
  ] }, { manualRole: manual, manualReady: manual, manualReceipt, silentAttach, manualGeometry, geometry, replay, conversation: () => ({ source: "codex", history_id: "before", turns: [] }) });
  const roster = snapshot([first], 1);
  if (liveGrid) {
    roster.panes[0]!.grid = liveGrid;
    fetchImpl = Object.assign((input: Parameters<typeof fetch>[0], init?: RequestInit) => {
      if (String(input).endsWith("/api/session/passive")) return Promise.resolve(Response.json({ snapshot: roster }));
      return fetch(input, init);
    }, { preconnect: fetch.preconnect });
  }
  const binding = sessionBinding(roster.panes[0]!, roster.herdr_lifetime);
  const local = machine([row({ target: binding ? { ...row().target!, binding } : null })]);
  if (terminalMirror) local.terminalMirror = true;
  const world = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [local] }).model;
  const agent_key = Object.keys(world.agents)[0]!;
  const states: unknown[] = [], enters: NativeEnter[] = [], pictures: string[] = [];
  const grids: Record<string, unknown>[] = [];
  const statuses: Record<string, unknown>[] = [];
  const terminal = focusedTerminal({ url: host.url, fetchImpl }, m => {
    if (m.type === "terminal.state") states.push(m);
    else pictures.push(m.type);
    if (m.type === "desk.terminal.grid") grids.push(m);
    if (m.type === "desk.terminal.status") statuses.push(m);
  }, () => false);
  terminal.onEnter = event => enters.push(event);
  const id = () => terminal.inputId(agent_key);
  const begin = () => terminal.action({ type: "terminal.begin", agent_key });
  const end = () => terminal.action({ type: "terminal.end", agent_key });
  const key = (key: string, text = "", shift = false, input_id = id() ?? "early") => terminal.action({
    type: "terminal.key", agent_key, input_id, text, key, shift, ctrl: false, alt: false, speak: true,
  });
  const wheel = (delta: number, col = 4, row = 2, input_id = id() ?? "early") => terminal.action({
    type: "terminal.wheel", agent_key, input_id, delta, col, row, shift: false, ctrl: false, alt: false,
  });
  const resize = (cols: number, rows: number) => terminal.action({
    type: "terminal.resize", agent_key, cols, rows,
  });
  const insert = (text: string, owner = new AbortController().signal) => terminal.insert(agent_key, id()!, text, owner);
  const writes = () => host.log.frames.filter(f => ["input", "keys", "insert"].includes(f.type));
  const roles = () => host.log.frames.filter(f => f.type === "role").map(f => f.mode);
  terminal(world, agent_key);
  return { ...host, states, enters, pictures, grids, statuses, terminal, world, agent_key, begin, end, key, wheel, resize, insert, writes, roles, id,
    async [Symbol.asyncDispose]() { terminal(emptyWorld(), null); await host.close(); } };
}

test("warm passive focus switches panes, drops old streams and disposes on disconnect", async () => {
  await using h = await setup();
  const a = h.world.agents[h.agent_key]!;
  const b = { ...a, key: "b", paneId: "p2", terminalId: "term-p2" };
  const world = { ...h.world, agents: { ...h.world.agents, b } };
  await until(() => h.grids.length === 1);
  h.resize(111, 44);
  h.terminal(world, null);
  await until(() => h.log.frames.at(-1)?.type === "detach");
  expect(h.connections()).toBe(1);
  h.terminal(world, b.key);
  await until(() => h.grids.length === 2);
  const before = h.pictures.length;
  h.terminal(world, a.key);
  expect(h.pictures.slice(before)).toEqual(["desk.terminal.grid"]);
  expect(h.grids[2]).toEqual({ ...h.grids[0] as object, seq: 3 });
  await until(() => h.log.frames.filter(f => f.type === "pty-ack").length === 3);
  await Bun.sleep(50);
  // Identical live replay after cached repaint emits no duplicate full-grid rebuild.
  expect(h.pictures.slice(before)).toEqual(["desk.terminal.grid"]);
  h.emit({ type: "pty-data", pane_id, data: "old", flow: { stream_id: "1", offset: 22 } });
  h.emit({ type: "input-ready", pane_id: b.paneId });
  await Bun.sleep(30);
  expect(h.log.frames.filter(f => f.type === "pty-ack").map(f => f.stream_id)).toEqual(["1", "2", "3"]);
  // Only the return to p1 waits on a role reply to fence its late frames.
  expect(h.roles()).toEqual(["observe", "observe"]);
  expect(h.log.frames.some(f => ["resize", "take-over", "input"].includes(f.type))).toBeFalse();
  expect(h.id()).toBeUndefined();
  h.terminal(emptyWorld(), null);
  await until(() => h.connections() === 0);
  h.terminal(world, null);
  await until(() => h.connections() === 1);
  h.drop(1012);
  await until(() => h.connections() === 0);
  h.terminal.dispose();
  await Bun.sleep(1100);
  expect(h.connections()).toBe(0);
});

test("four desks include the active one; a hit promotes it and eviction and shutdown dispose WASM", async () => {
  const engines = spyOn(ghostty, "newEngine");
  try {
    await using h = await setup();
    const a = h.world.agents[h.agent_key]!;
    const agents = { ...h.world.agents };
    for (const key of ["b", "c", "d", "e"]) agents[key] = { ...a, key, paneId: key, terminalId: `term-${key}` };
    const world = { ...h.world, agents };
    await until(() => h.grids.length === 1);
    for (const key of ["b", "c", "d"]) {
      const n = h.grids.length;
      h.terminal(world, key);
      await until(() => h.grids.length === n + 1);
    }
    const engine = (i: number) => engines.mock.results[i]!.value as ReturnType<typeof ghostty.newEngine>;
    expect(() => engine(0).history()).not.toThrow();
    h.terminal(world, a.key);
    expect(h.grids).toHaveLength(5);
    await until(() => h.log.frames.filter(f => f.type === "pty-ack").length === 5);
    h.terminal(world, "e");
    expect(() => engine(1).history()).toThrow("disposed");
    await until(() => h.grids.length === 6);
    h.terminal(world, "b");
    expect(h.grids).toHaveLength(6);
    h.terminal.dispose();
    for (let i = 0; i < engines.mock.calls.length; i++) expect(() => engine(i).history()).toThrow("disposed");
  } finally { engines.mockRestore(); }
});

test("a parked desk is forgotten on any identity or liveness change, even if restored before focus", async () => {
  await using h = await setup();
  const { world, agent_key: key } = h;
  const a = world.agents[key]!;
  const changed = (fields: Partial<typeof a>) => ({ ...world, agents: { [key]: { ...a, ...fields } } });
  for (const invalid of [changed({ freshness: "away" }), changed({ paneId: "other" }), changed({ terminalId: "new" }),
    changed({ agentKind: "other" }), changed({ target: { ...a.target!, binding: "other" } }), changed({ machineId: "other" }),
    { ...world, agents: {} }, { ...world, needsSnapshot: true }, { ...world, machines: {} }]) {
    const n = h.grids.length;
    await until(() => h.grids.length === n + 1);
    h.terminal(world, null);
    h.terminal(invalid);
    h.terminal(world, key);
    expect(h.grids).toHaveLength(n + 1);
  }
});

for (const exit of [{ type: "pane-exited", pane_id }, { type: "pty-exit", pane_id, code: 0 }, { type: "terminals-lost" }] as const) {
  test(`idle pooled socket evicts parked desks on ${exit.type}`, async () => {
    await using h = await setup();
    await until(() => h.grids.length === 1);
    h.terminal(h.world, null);
    await until(() => h.log.frames.at(-1)?.type === "detach");
    h.emit(exit);
    await Bun.sleep(25);
    h.terminal(h.world, h.agent_key);
    expect(h.grids).toHaveLength(1);
  });
}

test("each attach replays a fresh zstd stream, decoded across blocks and credited in plain bytes", async () => {
  const history = Array.from({ length: 60 }, (_, i) => `\x1b[36m${String(i).padStart(2, "0")}\x1b[0m survey row \u661f\r\n`).join("");
  const replay = await replayBlocks([history, history, "\x1b[1mlast\x1b[0m \u203a "]);
  await using h = await setup({ replay });
  const a = h.world.agents[h.agent_key]!;
  const world = { ...h.world, agents: { ...h.world.agents, b: { ...a, key: "b", paneId: "p2", terminalId: "term-p2" } } };
  await until(() => h.log.frames.filter(f => f.type === "pty-ack").length === 3);
  h.terminal(world, "b");
  await until(() => h.log.frames.filter(f => f.type === "pty-ack").length === 6);
  h.emit({ type: "pty-data", pane_id: "p2", data: "x", flow: { stream_id: "2", offset: replay.reduce((n, b) => n + Buffer.byteLength(b.data), 1) } });
  await until(() => h.log.frames.filter(f => f.type === "pty-ack").length === 7);
  const bytes = (n: number) => replay.slice(0, n).reduce((sum, b) => sum + Buffer.byteLength(b.data), 0);
  expect(h.log.frames.filter(f => f.type === "pty-ack").map(f => [f.stream_id, f.offset]))
    .toEqual([["1", bytes(1)], ["1", bytes(2)], ["1", bytes(3)], ["2", bytes(1)], ["2", bytes(2)], ["2", bytes(3)], ["2", bytes(3) + 1]]);
  expect(h.log.frames.filter(f => f.type === "attach").every(f => f.compress === "zstd")).toBeTrue();
  expect(replay.map(b => b.zstd !== undefined && b.zstd.length < Buffer.byteLength(b.data))).toEqual([true, true, false]);
  expect(replay[2]!.zstd).toBeUndefined();
});

test("a failed drive check demotes without ever sizing or arming the pane", async () => {
  const reply = Promise.withResolvers<Response>();
  const fetchImpl = Object.assign((input: Parameters<typeof fetch>[0], init?: RequestInit) =>
    String(input).endsWith("/api/health") ? reply.promise : fetch(input, init), { preconnect: fetch.preconnect });
  await using h = await setup({ fetchImpl });
  h.begin(); h.resize(115, 45);
  await until(() => h.roles().includes("interact"));
  await Bun.sleep(20);
  expect(h.log.frames.some(f => f.type === "attach")).toBeFalse();
  reply.resolve(Response.json({ auth: { authenticated: true, role: "observe" } }));
  await until(() => h.roles().at(-1) === "observe" && h.grids.length === 1);
  h.key("Enter");
  expect(h.id()).toBeUndefined();
  expect(h.log.frames.some(f => f.type === "resize" || (f.type === "attach" && f.cols === 115))).toBeFalse();
  expect(h.writes()).toBeEmpty();
});

test("viewer theme swaps on a lead and reparented helper do not send host traffic or revoke input", async () => {
  using local = device();
  await Bun.write(local.config, dark);
  await using h = await setup();
  h.begin();
  await until(() => !!h.id() && h.log.frames.some(f => f.type === "pty-ack"));
  const id = h.id();
  const repaint = async (theme: string) => {
    const sent = h.log.frames.length, count = h.pictures.length;
    await Bun.write(local.config, theme);
    await until(() => h.pictures.length > count);
    expect(h.pictures.slice(count)).toEqual(["desk.terminal.grid"]);
    expect(h.log.frames).toHaveLength(sent);
  };
  await repaint(light);
  expect(h.id()).toBe(id);
  const agent = h.world.agents[h.agent_key]!;
  // Reparenting as a helper keeps the active grant intact and theme swaps send no host traffic.
  h.terminal({ ...h.world, agents: { [agent.key]: { ...agent, helper: true as const, parentKey: "lead" } } });
  await repaint(dark);
  expect(h.id()).toBe(id);
  expect(h.roles()).toEqual(["observe", "interact"]);
});

async function approve(h: Awaited<ReturnType<typeof setup>>) {
  await until(() => h.roles().length === 2);
  h.emit({ type: "role-ack", mode: "observe" });
  h.emit({ type: "input-ready", pane_id });
  h.emit({ type: "role-ack", mode: "interact" });
}

test("one explicit begin needs a role grant, one direct attach and fresh readiness", async () => {
  await using h = await setup({ manual: true });
  h.begin(); h.begin(); h.key("Enter");
  await approve(h);
  await until(() => h.log.frames.some(f => f.type === "pty-ack"));
  expect(h.log.frames.filter(f => f.type === "attach")).toMatchObject([{ keep_size: true, compress: "zstd" }]);
  expect(h.id()).toBeUndefined();
  h.key("Enter");
  h.emit({ type: "input-ready", pane_id });
  await until(() => !!h.id());
  const id = h.id()!;
  expect(h.states).toEqual([{ type: "terminal.state", agent_key: h.agent_key, input_id: id, ready: true, message: "" }]);
  h.key("Enter", "", false, "stale"); h.key("", "星"); h.key("Enter", "", true); h.key("Up"); h.key("Enter");
  await until(() => h.enters.length === 1);
  expect(h.writes().map(f => "text" in f && f.text)).toEqual(["星", "\x1b\r", "\x1b[A", "\r"]);
  expect(h.enters[0]).toMatchObject({ speak: true, input_id: id });
  h.end(); h.key("Enter", "", false, id);
  await until(() => h.roles().length === 3);
  expect(h.roles()).toEqual(["observe", "interact", "observe"]);
  expect(h.enters[0]!.signal.aborted).toBeTrue();
  expect(h.id()).toBeUndefined();
  expect(h.states.at(-1)).toMatchObject({ ready: false, input_id: "" });
  expect(h.log.frames.some(f => ["resize", "release-size", "take-over", "submit"].includes(f.type))).toBeFalse();
  h.terminal(h.world, null);
  await until(() => h.log.frames.some(f => f.type === "detach"));
  expect(h.writes()).toHaveLength(4);
});

test("helpers share the canonical interactive, insert, and resize path as leads", async () => {
  await using h = await setup({ geometry: { cols: 200, rows: 120 } });
  const agent = h.world.agents[h.agent_key]!;
  const helperWorld = { ...h.world, agents: { [agent.key]: { ...agent, helper: true as const, parentKey: "lead" } } };
  h.terminal(helperWorld, agent.key);
  h.begin();
  h.resize(160, 48);
  await until(() => !!h.id());
  expect(h.log.frames.filter(f => f.type === "attach")).toEqual([{ type: "attach", pane_id, cols: 160, rows: 48, flow_control: "ack", compress: "zstd" }]);
  expect(h.log.frames.some(f => f.type === "resize")).toBeFalse();
  expect(await h.insert("check helper")).toBeTrue();
  h.key("Enter");
  await until(() => h.writes().length === 2);
  expect(h.writes()).toMatchObject([{ type: "insert", text: "check helper" }, { type: "input", text: "\r" }]);
});

test("losing focus or machine drive cancels a delayed approval check", async () => {
  await using h = await setup();
  const owner = new AbortController();
  const reply = Promise.withResolvers<Response>();
  const prompts: unknown[] = [];
  let polls = 0;
  const fetchImpl = Object.assign(() => { polls++; return reply.promise; }, { preconnect: fetch.preconnect });
  let world = h.world;
  const card = deskCard({ url: h.url, fetchImpl }, { via: "off" }, h.terminal, () => {}, owner.signal,
    () => world, event => { if (event.kind === "prompt") prompts.push(event); }, () => {});
  try {
    card.focus(h.agent_key);
    await until(() => polls === 1);
    const agent = world.agents[h.agent_key]!;
    world = { ...world, agents: { [agent.key]: { ...agent, freshness: "away" } } };
    h.terminal(world);
    card.sync();
    reply.resolve(Response.json({ prompt: { id: "late" } }));
    await Bun.sleep(0);
    expect(prompts).toBeEmpty();
    card.focus(null);
    card.focus(agent.key);
    await Bun.sleep(0);
    expect(polls).toBe(1);
  } finally { owner.abort(); }
});

test("without a chat target, direct keys and one-line insertion still require the same live agent", async () => {
  await using h = await setup({ confirmed: false, runtime: "pty-cli" });
  h.begin();
  await until(() => !!h.id());
  const id = h.id()!;
  expect(await h.terminal.insert(h.agent_key, "old", "wrong", new AbortController().signal)).toBeFalse();
  expect(await h.insert("cancelled", AbortSignal.abort())).toBeFalse();
  for (const text of ["", "\t", "a\rb", "a\nb", "\x1b", "\ud800", "x".repeat(32769)]) expect(await h.insert(text)).toBeFalse();
  expect(await h.insert("say 星")).toBeTrue();
  h.key("Down");
  await until(() => h.writes().length === 2);
  expect(h.writes()).toMatchObject([{ type: "insert", text: "say 星" }, { type: "keys", keys: ["down"] }]);
  h.advance(1);
  expect(await h.insert("approval")).toBeFalse();
  h.advance(1);
  await until(() => !h.id());
  h.key("Enter", "", false, id);
  expect(h.writes()).toHaveLength(2);
});

test("held text blocks only insertion; a fresh denial of drive also retires the keyboard", async () => {
  let held = true;
  const fetchImpl = Object.assign((input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    if (held && url.pathname === "/api/pane/prompt") return Promise.resolve(Response.json({ prompt: null, restored: "held" }));
    if (!held && url.pathname === "/api/health") return Promise.resolve(Response.json({ auth: { authenticated: true, role: "observe" } }));
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  await using h = await setup({ fetchImpl });
  h.begin();
  await until(() => !!h.id());
  const id = h.id()!;
  expect(await h.insert("held")).toBeFalse();
  expect(h.id()).toBe(id);
  held = false;
  expect(await h.insert("denied")).toBeFalse();
  expect(h.id()).toBeUndefined();
  h.key("Enter", "", false, id);
  expect(h.writes()).toBeEmpty();
});

test("permission and feature loss revoke input even on a still-attached socket", async () => {
  await using h = await setup();
  h.begin();
  await until(() => !!h.id());
  const old = h.id()!;
  h.emit({ type: "features", features: ["input-ready"], connection: "1" });
  await Bun.sleep(25);
  expect(h.id()).toBeUndefined();
  h.key("Enter", "", false, old);
  expect(h.writes()).toBeEmpty();
});

test("no Enter attribution before the previous writes have receipts", async () => {
  await using h = await setup({ manualReceipt: true });
  h.begin();
  await until(() => !!h.id());
  h.key("", "unconfirmed");
  await until(() => h.log.requests.some(r => r.includes("/pane/conversation")));
  await Bun.sleep(20);
  h.key("Enter");
  await until(() => h.writes().length === 2);
  const enter = h.writes()[1];
  if (enter?.type !== "input" || !enter.id) throw Error("missing Enter");
  h.emit({ type: "input-result", pane_id, id: enter.id, ok: true });
  await until(() => h.enters.length === 1);
  expect(h.enters[0]?.evidence).toBeUndefined();
});

test("a refused insert cannot be credited to a simultaneous Enter or fall back to typing", async () => {
  await using h = await setup({ manualReceipt: true });
  h.begin();
  await until(() => !!h.id());
  const inserted = h.insert("dictation");
  await until(() => h.writes().length === 1);
  await Bun.sleep(20);
  h.key("Enter");
  await until(() => h.writes().length === 2);
  const [insert, enter] = h.writes();
  if (insert?.type !== "insert" || enter?.type !== "input" || !enter.id) throw Error("unexpected delivery");
  h.emit({ type: "insert-result", pane_id, id: insert.id, ok: false });
  expect(await inserted).toBeFalse();
  h.emit({ type: "input-result", pane_id, id: enter.id, ok: true });
  await until(() => h.enters.length === 1);
  expect(h.enters[0]?.evidence).toBeUndefined();
  expect(h.writes()).toHaveLength(2);
});

test("cached paint survives a slow, blank replay prefix but never grants a new sit", async () => {
  const gate = Promise.withResolvers<void>();
  let checks = 0;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    if (String(input).endsWith("/api/health") && ++checks === 2) await gate.promise;
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  await using h = await setup({ manual: true, silentAttach: true, fetchImpl });
  h.begin();
  await approve(h);
  const attaches = () => h.log.frames.filter(f => f.type === "attach");
  await until(() => attaches().length === 1);
  h.emit({ type: "pty-data", pane_id, data: "old" });
  h.emit({ type: "input-ready", pane_id });
  await until(() => !!h.id());
  const old = h.id()!;
  h.emit({ type: "pty-data", pane_id, data: " desk" });
  await until(() => h.pictures.at(-1) === "desk.terminal.rows");
  h.emit({ type: "pty-data", pane_id, data: "\x1b[?2026hpartial" });
  await until(() => h.log.frames.filter(f => f.type === "pty-ack").length === 3);
  h.terminal(h.world, null);
  const n = h.pictures.length;
  await Bun.sleep(1050); // the old synchronized-output hold cannot fire while parked
  h.terminal(h.world, h.agent_key);
  expect(h.pictures.slice(n)).toEqual(["desk.terminal.grid"]);
  expect(h.grids[1]).toMatchObject({ seq: 3, cols: 80, rows: 24 });
  expect(JSON.stringify(h.grids[1])).toContain("old desk");
  h.begin(); h.resize(100, 30);
  await until(() => checks === 2 && h.roles().length === 4);
  h.emit({ type: "role-ack", mode: "observe" });
  h.emit({ type: "role-ack", mode: "interact" });
  h.emit({ type: "input-ready", pane_id });
  await Bun.sleep(25);
  h.key("Enter", "", false, old);
  expect(h.id()).toBeUndefined();
  expect(attaches()).toHaveLength(1);
  gate.resolve();
  await until(() => attaches().length === 2);
  await Bun.sleep(1250); // even the slow-attach notice must not erase the snapshot
  expect(h.pictures.slice(n)).toEqual(["desk.terminal.grid"]);
  h.emit({ type: "pty-data", pane_id, data: "\x1b[2J\x1b[H", replay: true });
  await Bun.sleep(40);
  expect(h.pictures.slice(n)).toEqual(["desk.terminal.grid"]);
  h.emit({ type: "pty-data", pane_id, data: "fresh", replay: true });
  await until(() => h.grids.length === 3);
  expect(h.grids[2]).toMatchObject({ seq: 4, cols: 100, rows: 30 });
  expect(JSON.stringify(h.grids[2])).not.toContain("old desk");
  expect(JSON.stringify(h.grids[2])).toContain("fresh");
  h.key("Enter"); h.resize(105, 32);
  expect(h.id()).toBeUndefined();
  expect(h.writes()).toBeEmpty();
  expect(h.log.frames.some(f => f.type === "resize")).toBeFalse();
  h.emit({ type: "input-ready", pane_id });
  await until(() => !!h.id());
  expect(h.id()).not.toBe(old);
  h.key("Enter");
  await until(() => h.writes().length === 1);
});

test("a silent attach shows a notice, never accepts blind typing and recovers on a late first paint", async () => {
  await using h = await setup({ silentAttach: true });
  h.begin();
  await until(() => h.pictures.includes("desk.terminal.status"));
  expect(h.id()).toBeUndefined();
  h.key("Enter");
  expect(h.roles()).toEqual(["observe", "interact"]);
  h.emit({ type: "pty-data", pane_id, data: "late draw" });
  await until(() => h.pictures.includes("desk.terminal.grid") && !!h.id());
  expect(h.writes()).toBeEmpty();
});

test("a lost runtime may replace every agent with a shell, even without individual exits", async () => {
  await using h = await setup();
  h.begin();
  await until(() => !!h.id());
  const old = h.id()!;
  h.emit({ type: "terminals-lost" });
  await Bun.sleep(30);
  h.key("Enter", "", false, old);
  expect(h.id()).toBeUndefined();
  expect(h.writes()).toBeEmpty();
});

test("a refused role and an old readiness frame grant no authority", async () => {
  await using h = await setup({ manual: true });
  h.begin();
  await until(() => h.roles().length === 2);
  h.emit({ type: "role-ack", mode: "observe" });
  h.emit({ type: "role-ack", mode: "observe" });
  h.emit({ type: "input-ready", pane_id });
  await until(() => !!h.states.length);
  h.begin(); h.key("Enter");
  expect(h.states.at(-1)).toMatchObject({ ready: false, input_id: "" });
  expect(h.roles().filter(r => r === "interact")).toHaveLength(1);
  expect(h.writes()).toBeEmpty();
});

test("only a delivered, literal World turn has pre-Enter evidence; edits and late receipts abstain", async () => {
  await using h = await setup({ manualReceipt: true });
  h.begin();
  await until(() => !!h.id());
  const receipt = (index: number) => {
    const f = h.writes()[index];
    if (f?.type !== "input" || !f.id) throw Error("missing receipt request");
    h.emit({ type: "input-result", id: f.id, pane_id, ok: true });
  };
  h.key("", "hello");
  await until(() => h.log.requests.some(r => r.includes("/pane/conversation")));
  await Bun.sleep(20);
  h.key("Enter");
  await until(() => h.writes().length === 2);
  expect(h.enters).toBeEmpty();
  receipt(0); receipt(1); receipt(1);
  await until(() => h.enters.length === 1);
  const proof = h.enters[0]!.evidence;
  expect(proof?.before.history_id).toBe("before");
  expect(proof?.matches("hello")).toBeTrue();
  expect(proof?.matches("other")).toBeFalse();
  h.key("", "x"); h.key("Backspace"); h.key("Enter"); h.key("Enter");
  await until(() => h.writes().length === 6);
  receipt(2); receipt(3); receipt(4);
  await until(() => h.enters.length === 2);
  expect(h.enters[1]?.evidence).toBeUndefined();
  h.end(); receipt(5);
  await Bun.sleep(15);
  expect(h.enters).toHaveLength(2);
});

test("cancellation during verification, prompt, and stale focus never insert", async () => {
  await using h = await setup();
  h.begin();
  await until(() => !!h.id());
  const take = new AbortController();
  const cancelled = h.insert("cancelled", take.signal);
  take.abort();
  expect(await cancelled).toBeFalse();
  const pending = h.insert("changed");
  h.terminal(reduce(h.world, { kind: "prompt", machineId: "local", paneId: pane_id, pending: true, at: 1 }).model);
  expect(await pending).toBeFalse();
  h.terminal(h.world);
  const lost = h.insert("lost");
  h.terminal(h.world, null);
  expect(await lost).toBeFalse();
  expect(h.writes()).toBeEmpty();
});

test("loss, stale readiness and reconnect cannot arm or replay; a new sit gets a new id", async () => {
  await using h = await setup();
  h.begin();
  await until(() => !!h.id());
  const id = h.id()!;
  h.emit({ type: "input-ready", pane_id, ready: false });
  h.emit({ type: "input-ready", pane_id });
  await until(() => !h.id());
  h.key("Enter", "", false, id);
  const grids = h.grids.length;
  h.drop(1012);
  await until(() => h.grids.length > grids);
  expect(h.roles().filter(r => r === "interact")).toHaveLength(1);
  expect(h.id()).toBeUndefined();
  h.end(); h.begin();
  await until(() => !!h.id());
  expect(h.id()).not.toBe(id);
  h.key("Enter", "", false, id);
  h.terminal({ ...h.world, needsSnapshot: true });
  expect(h.id()).toBeUndefined();
  expect(h.writes()).toBeEmpty();
});

test("a late receipt from a left sit cannot answer a write on the reused socket", async () => {
  await using h = await setup({ manualReceipt: true });
  h.begin();
  await until(() => !!h.id());
  h.key("", "a");
  h.terminal(h.world, null);
  h.terminal(h.world, h.agent_key);
  h.begin();
  await until(() => !!h.id());
  h.key("", "b");
  await until(() => h.writes().length === 2);
  expect(h.connections()).toBe(1);
  const [old, fresh] = h.writes() as { id: number }[];
  expect(fresh!.id).not.toBe(old!.id);
});

test("unrelated session-changed preserves focus and delivers subsequent keys", async () => {
  const first = { pane: pane_id, conversation: "orbit", confirmed: true, status: "idle" as const };
  const other = { pane: "p2", conversation: "helper", confirmed: true, status: "working" as const };
  await using h = await setup({ steps: [
    { at_ms: 0, roster: [first] },
    { at_ms: 1, roster: [first, other] },
    { at_ms: 2, roster: [first] },
  ] });
  h.begin();
  await until(() => !!h.id());
  const id = h.id()!;
  const healthChecks = () => h.log.requests.filter(r => r.startsWith("GET /api/health")).length;
  const before = healthChecks();
  h.advance(1);
  await until(() => healthChecks() > before);
  await Bun.sleep(20);
  expect(h.id()).toBe(id);
  const mid = healthChecks();
  h.advance(1);
  h.emit({ type: "session-changed" });
  await until(() => healthChecks() > mid);
  await Bun.sleep(20);
  expect(h.id()).toBe(id);
  expect(h.roles()).toEqual(["observe", "interact"]);
  h.key("", "a");
  await until(() => h.writes().length === 1);
  expect(h.writes()[0]).toMatchObject({ type: "input", pane_id, text: "a" });
});

test("session-changed that switches the focused pane revokes authority and blocks keys", async () => {
  const first = { pane: pane_id, conversation: "orbit", confirmed: true, status: "idle" as const };
  await using h = await setup({ steps: [
    { at_ms: 0, roster: [first] },
    { at_ms: 1, roster: [{ ...first, conversation: "replacement" }] },
  ] });
  h.begin();
  await until(() => !!h.id());
  const id = h.id()!;
  h.advance(1);
  await until(() => !h.id());
  expect(h.states.at(-1)).toMatchObject({ ready: false, input_id: "", message: "Session changed" });
  h.key("Enter", "", false, id);
  await Bun.sleep(20);
  expect(h.writes()).toBeEmpty();
});

test("end then begin while awaiting observe role-ack promotes cleanly once observe ack arrives", async () => {
  await using h = await setup({ manual: true });
  h.begin();
  await approve(h);
  await until(() => h.log.frames.some(f => f.type === "pty-ack"));
  h.emit({ type: "input-ready", pane_id });
  await until(() => !!h.id());
  const firstId = h.id()!;

  h.end();
  await until(() => h.roles().length === 3);
  expect(h.id()).toBeUndefined();
  const statesAfterEnd = h.states.length;
  h.begin();
  await Bun.sleep(20);
  expect(h.states.slice(statesAfterEnd)).toBeEmpty();
  expect(h.id()).toBeUndefined();

  h.emit({ type: "role-ack", mode: "observe" });
  await until(() => h.roles().length === 4);
  expect(h.roles()).toEqual(["observe", "interact", "observe", "interact"]);
  h.emit({ type: "role-ack", mode: "interact" });
  await until(() => h.log.frames.filter(f => f.type === "attach" && f.keep_size === true).length === 2);
  h.emit({ type: "input-ready", pane_id });
  await until(() => !!h.id());
  expect(h.id()).not.toBe(firstId);
  h.key("", "x");
  await until(() => h.writes().length === 1);
  expect(h.writes()[0]).toMatchObject({ type: "input", pane_id, text: "x" });
});

test("overlapped verify never grants before input-ready and re-verifies on mid-handshake session-changed", async () => {
  const first = { pane: pane_id, conversation: "orbit", confirmed: true, status: "idle" as const };
  const other = { pane: "p2", conversation: "side", confirmed: true, status: "working" as const };
  await using h = await setup({ manual: true, steps: [
    { at_ms: 0, roster: [first] },
    { at_ms: 1, roster: [first, other] },
  ] });
  h.begin();
  await approve(h);
  await until(() => h.log.frames.some(f => f.type === "pty-ack"));
  const healthChecks = () => h.log.requests.filter(r => r.startsWith("GET /api/health")).length;
  await until(() => healthChecks() === 1);
  await Bun.sleep(20);
  expect(h.id()).toBeUndefined();

  h.advance(1);
  h.emit({ type: "input-ready", pane_id });
  await until(() => !!h.id());
  expect(healthChecks()).toBeGreaterThanOrEqual(2);
});

test("mid-handshake session-changed switching the pane blocks stale overlapped verify and revokes", async () => {
  const first = { pane: pane_id, conversation: "orbit", confirmed: true, status: "idle" as const };
  let holdNext = false;
  let release: (() => void) | undefined;
  const held = new Promise<void>(resolve => { release = resolve; });
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    if (holdNext && url.pathname === "/api/health") {
      holdNext = false;
      await held;
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  await using h = await setup({ manual: true, fetchImpl, steps: [
    { at_ms: 0, roster: [first] },
    { at_ms: 1, roster: [{ ...first, conversation: "replacement" }] },
  ] });
  h.begin();
  await approve(h);
  await until(() => h.log.frames.some(f => f.type === "pty-ack"));
  await until(() => h.log.requests.some(r => r.startsWith("GET /api/health")));
  await Bun.sleep(20);
  expect(h.id()).toBeUndefined();

  holdNext = true;
  h.advance(1);
  h.emit({ type: "input-ready", pane_id });
  await Bun.sleep(25);
  expect(h.id()).toBeUndefined();
  release!();
  await until(() => h.states.length > 0);
  expect(h.id()).toBeUndefined();
  expect(h.states.at(-1)).toMatchObject({ ready: false, input_id: "", message: "Session changed" });
});

test("begin verifies identity during the observe handshake so input-ready grants and resizes without another round-trip", async () => {
  await using h = await setup({ manual: true, geometry: { cols: 80, rows: 24 } });
  const healthChecks = () => h.log.requests.filter(r => r.startsWith("GET /api/health")).length;
  await until(() => h.roles().length === 1);
  h.begin();
  h.resize(132, 42);
  await until(() => healthChecks() === 1);
  expect(h.log.frames.some(f => f.type === "pty-ack")).toBeFalse();
  await Bun.sleep(30);

  await approve(h);
  await until(() => h.log.frames.some(f => f.type === "pty-ack"));
  expect(h.log.frames.filter(f => f.type === "attach")).toEqual([{ type: "attach", pane_id, cols: 132, rows: 42, flow_control: "ack", compress: "zstd" }]);
  expect(h.id()).toBeUndefined();
  expect(h.log.frames.some(f => f.type === "resize")).toBeFalse();
  h.emit({ type: "input-ready", pane_id });
  await until(() => !!h.id());
  expect(h.log.frames.filter(f => f.type === "resize")).toBeEmpty();
  expect(healthChecks()).toBe(1);
});

test("session-changed during the observe handshake discards the early verification before any grant", async () => {
  const first = { pane: pane_id, conversation: "orbit", confirmed: true, status: "idle" as const };
  const other = { pane: "p2", conversation: "side", confirmed: true, status: "working" as const };
  let hold: PromiseWithResolvers<void> | undefined, held = false;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    if (hold && url.pathname === "/api/health") {
      held = true;
      await hold.promise;
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  const healthChecks = (h: { log: { requests: string[] } }) => h.log.requests.filter(r => r.startsWith("GET /api/health")).length;
  const handshake = async (h: Awaited<ReturnType<typeof setup>>) => {
    await approve(h);
    h.emit({ type: "input-ready", pane_id });
  };

  {
    await using h = await setup({ manual: true, fetchImpl, steps: [
      { at_ms: 0, roster: [first] },
      { at_ms: 1, roster: [first, other] },
    ] });
    h.begin();
    await until(() => healthChecks(h) === 1);
    await Bun.sleep(20);
    hold = Promise.withResolvers();
    h.advance(1);
    await until(() => held);
    await handshake(h);
    await Bun.sleep(25);
    expect(h.id()).toBeUndefined();
    hold.resolve();
    hold = undefined;
    await until(() => h.log.frames.some(f => f.type === "pty-ack"));
    expect(h.id()).toBeUndefined();
    h.emit({ type: "input-ready", pane_id });
    await until(() => !!h.id());
  }

  await using h = await setup({ manual: true, steps: [
    { at_ms: 0, roster: [first] },
    { at_ms: 1, roster: [{ ...first, conversation: "replacement" }] },
  ] });
  h.begin();
  await until(() => healthChecks(h) === 1);
  await Bun.sleep(20);
  h.advance(1);
  await until(() => h.states.length > 0);
  expect(h.states.at(-1)).toMatchObject({ ready: false, input_id: "", message: "Session changed" });
  await until(() => h.roles().length === 3);
  h.emit({ type: "role-ack", mode: "observe" });
  h.emit({ type: "role-ack", mode: "interact" });
  h.emit({ type: "input-ready", pane_id });
  await Bun.sleep(25);
  expect(h.log.frames.some(f => f.type === "attach")).toBeFalse();
  expect(h.id()).toBeUndefined();
  expect(h.roles()).toEqual(["observe", "interact", "observe"]);
});

test("terminal.wheel encodes mouse wheel when granted, falls back on normal screen, and blocks unauthorized writes", async () => {
  await using h = await setup();
  await until(() => h.log.frames.some(f => f.type === "pty-ack"));
  // Before begin: wheel is ignored even if mouse mode is enabled.
  h.emit({ type: "pty-data", pane_id, data: "\x1b[?1000h\x1b[?1006h" });
  await Bun.sleep(50);
  h.wheel(1, 10, 5, "early");
  expect(h.writes()).toBeEmpty();

  h.begin();
  await until(() => !!h.id());
  const id = h.id()!;

  // Stale/wrong input_id is ignored.
  h.wheel(1, 10, 5, "stale");
  await Bun.sleep(20);
  expect(h.writes()).toBeEmpty();

  // Valid grant + SGR mouse mode sends encoded wheel sequence without disturbing draft.
  h.key("", "hello");
  await until(() => h.log.requests.some(r => r.includes("/pane/conversation")));
  await Bun.sleep(20);
  h.wheel(1, 10, 5, id);
  h.wheel(-1, 10, 5, id);
  await until(() => h.writes().length === 3);
  expect(h.writes().map(f => "text" in f && f.text)).toEqual(["hello", "\x1b[<64;11;6M", "\x1b[<65;11;6M"]);
  h.key("Enter");
  await until(() => h.enters.length === 1);
  expect(h.enters[0]?.evidence?.matches("hello")).toBeTrue();

  // Normal screen (mouse off, alternate off) falls back to local scrollback without writing to host.
  h.emit({ type: "pty-data", pane_id, data: "\x1b[?1000l\x1b[?1006l" + "line\r\n".repeat(40) });
  await Bun.sleep(60);
  const writesBefore = h.writes().length;
  const picsBefore = h.pictures.length;
  h.wheel(1, 10, 5, id);
  await until(() => h.pictures.length > picsBefore);
  expect(h.writes()).toHaveLength(writesBefore);

  // Ending input revokes grant so subsequent wheel writes are never forwarded to host.
  h.end();
  await until(() => !h.id());
  h.emit({ type: "pty-data", pane_id, data: "\x1b[?1000h\x1b[?1006h" });
  await Bun.sleep(50);
  h.wheel(1, 10, 5, id);
  await Bun.sleep(20);
  expect(h.writes()).toHaveLength(writesBefore);
});

test("terminal.resize applies pending handshake resize once ready, deduplicates, and sends release-size before observe on end", async () => {
  await using h = await setup({ manual: true, geometry: { cols: 80, rows: 24 } });
  await until(() => h.roles().length === 1);
  h.emit({ type: "role-ack", mode: "observe" });
  await until(() => h.log.frames.some(f => f.type === "pty-ack"));
  // Observe-only resize before begin is ignored and never queued.
  h.resize(110, 30);
  expect(h.log.frames.some(f => f.type === "resize")).toBeFalse();

  // Without a target the attach keeps size. Later requests queue until ready.
  h.begin();
  h.emit({ type: "input-ready", pane_id });
  await until(() => h.roles().length === 2);
  h.emit({ type: "role-ack", mode: "interact" });
  await until(() => h.log.frames.some(f => f.type === "attach" && f.keep_size === true));
  h.resize(100, 32);
  h.resize(132, 42);
  expect(h.log.frames.some(f => f.type === "resize")).toBeFalse();
  h.emit({ type: "input-ready", pane_id });
  await until(() => !!h.id() && h.log.frames.some(f => f.type === "resize"));
  expect(h.log.frames.filter(f => f.type === "resize")).toEqual([{ type: "resize", pane_id, cols: 132, rows: 42 }]);

  // Duplicate size matching live grid is skipped; new size is sent.
  h.resize(132, 42);
  await Bun.sleep(20);
  expect(h.log.frames.filter(f => f.type === "resize")).toHaveLength(1);
  h.resize(150, 48);
  await until(() => h.log.frames.filter(f => f.type === "resize").length === 2);
  expect(h.log.frames.filter(f => f.type === "resize").at(-1)).toEqual({ type: "resize", pane_id, cols: 150, rows: 48 });

  // End sends release-size before demoting back to observe role.
  h.end();
  await until(() => h.roles().length === 3);
  const releaseIdx = h.log.frames.findIndex(f => f.type === "release-size");
  const lastObserveIdx = h.log.frames.findLastIndex(f => f.type === "role" && f.mode === "observe");
  expect(releaseIdx).toBeGreaterThan(-1);
  expect(releaseIdx).toBeLessThan(lastObserveIdx);
  expect(h.log.frames[releaseIdx]).toEqual({ type: "release-size", pane_id });

  // A late reply from the detached driver must not size the passive attachment.
  h.emit({ type: "pane-geometry", pane_id, cols: 150, rows: 48 });
  h.emit({ type: "role-ack", mode: "observe" });
  await until(() => h.log.frames.filter(f => f.type === "attach").length === 3);
  expect(h.log.frames.findLast(f => f.type === "attach")).toMatchObject({ cols: 120, rows: 36 });
});

test("terminal.resize resizes helpers, ignores fixed panes and non-drivable machines, and sends release-size on focus loss", async () => {
  await using fixed = await setup({ geometry: { cols: 90, rows: 30, fixed: true } });
  fixed.begin();
  fixed.resize(120, 40);
  await until(() => !!fixed.id());
  expect(fixed.grids[0]).toMatchObject({ cols: 90, rows: 30, fixed: true });
  fixed.resize(140, 44);
  await Bun.sleep(25);
  fixed.end();
  await until(() => fixed.roles().length === 3);
  expect(fixed.log.frames.some(f => f.type === "resize" || f.type === "release-size")).toBeFalse();

  await using h = await setup({ geometry: { cols: 80, rows: 24 } });
  h.begin();
  await until(() => !!h.id());
  expect(h.grids[0]).not.toHaveProperty("fixed");
  // Matching current live grid skips redundant resize and does not emit release-size.
  h.resize(80, 24);
  await Bun.sleep(20);
  expect(h.log.frames.some(f => f.type === "resize")).toBeFalse();

  // Out-of-bounds sizes are ignored.
  h.resize(0, 40);
  h.resize(1001, 40);
  h.resize(500, 101);
  await Bun.sleep(20);
  expect(h.log.frames.some(f => f.type === "resize")).toBeFalse();

  // Valid resize followed by focus loss (without end) releases size before detach.
  h.resize(140, 45);
  await until(() => h.log.frames.some(f => f.type === "resize"));
  h.terminal(h.world, null);
  await until(() => h.log.frames.some(f => f.type === "detach"));
  const releaseIdx = h.log.frames.findLastIndex(f => f.type === "release-size");
  const detachIdx = h.log.frames.findLastIndex(f => f.type === "detach");
  expect(releaseIdx).toBeGreaterThan(-1);
  expect(releaseIdx).toBeLessThan(detachIdx);

  // Helper panes resize and release-size identically to leads.
  const agent = h.world.agents[h.agent_key]!;
  const helperWorld = { ...h.world, agents: { [agent.key]: { ...agent, helper: true as const } } };
  const framesBefore = h.log.frames.length;
  h.terminal(helperWorld, agent.key);
  h.begin();
  h.resize(130, 40);
  await until(() => h.log.frames.slice(framesBefore).some(f => f.type === "attach" && f.cols === 130 && f.rows === 40));
  h.end();
  await until(() => h.log.frames.slice(framesBefore).some(f => f.type === "release-size"));

  // Non-drivable machines ignore terminal.resize and send no resize frames.
  h.terminal(h.world, null);
  const readOnlyWorld = {
    ...h.world,
    machines: { ...h.world.machines, [agent.machineId]: { ...h.world.machines[agent.machineId]!, drive: false } },
  };
  const roBefore = h.log.frames.length;
  h.terminal(readOnlyWorld, agent.key);
  await until(() => h.log.frames.slice(roBefore).some(f => f.type === "pty-ack"));
  h.begin();
  h.resize(130, 40);
  await Bun.sleep(25);
  expect(h.log.frames.slice(roBefore).some(f => f.type === "resize" || f.type === "release-size")).toBeFalse();
});

test("direct sizing sit adopts requested geometry without pane-geometry when input-ready precedes pty-data", async () => {
  await using h = await setup({ silentAttach: true, geometry: { cols: 200, rows: 120 } });
  h.begin();
  h.resize(132, 42);
  await until(() => h.log.frames.some(f => f.type === "attach" && f.cols === 132 && f.rows === 42));
  // Real Ovis omits pane-geometry on a fresh driving attach and sends input-ready before pty-data.
  h.emit({ type: "pty-data", pane_id, data: "\x1b[?2026h\x1b[2J\x1b[Hlive pane\x1b[?2026l" });
  await until(() => !!h.id() && h.grids.length === 1);
  expect(h.grids[0]).toMatchObject({ cols: 132, rows: 42 });
  expect(h.statuses.some(s => s.message === "Terminal view unavailable")).toBeFalse();
  // Matching resize after grant should not resend a redundant wire resize.
  h.resize(132, 42);
  await Bun.sleep(25);
  expect(h.log.frames.some(f => f.type === "resize")).toBeFalse();
  h.key("", "a");
  await until(() => h.writes().length === 1);
  expect(h.writes()[0]).toMatchObject({ type: "input", pane_id, text: "a" });
});

test("direct sizing sit holds stale pre-SIGWINCH replay until synchronized live redraw closes", async () => {
  await using h = await setup({ silentAttach: true, geometry: { cols: 200, rows: 120 } });
  h.begin();
  h.resize(132, 42);
  await until(() => h.log.frames.some(f => f.type === "attach" && f.cols === 132 && f.rows === 42));
  h.emit({ type: "pty-data", pane_id, data: "garbled 200x120 reflow\r\n", replay: true });
  await Bun.sleep(60);
  // Pre-SIGWINCH replay is held back instead of flashing before the app redraws.
  expect(h.grids).toBeEmpty();
  h.emit({ type: "pty-data", pane_id, data: "\x1b[?2026h\x1b[2J\x1b[Hsettled 132x42\x1b[?2026l" });
  await until(() => h.grids.length === 1 && !!h.id());
  expect(h.grids).toHaveLength(1);
  expect(h.grids[0]).toMatchObject({ cols: 132, rows: 42 });
  expect((h.grids[0]!.runs as unknown[][][])[0]![0]![1]).toBe("settled 132x42");
});

const panel = { cols: 262, rows: 72 };
const defaultPty = { cols: 200, rows: 120 };
for (const [name, liveGrid] of [["reverted", defaultPty], ["unchanged", panel], ["unknown", undefined]] as const) {
  test(`cached direct attach without pane-geometry: ${name} host grid`, async () => {
    await using h = await setup({ silentAttach: true, manualGeometry: true, geometry: liveGrid, liveGrid });
    const sit = () => { h.begin(); h.resize(panel.cols, panel.rows); };
    const attaches = () => h.log.frames.filter(f => f.type === "attach");
    const cached = "\x1b[?2026h\x1b[2J\x1b[Hfirst visit\x1b[?2026l";
    sit();
    await until(() => attaches().length === 1);
    h.emit({ type: "pty-data", pane_id, data: cached });
    await until(() => !!h.id());
    h.terminal(h.world, null);
    await until(() => h.log.frames.some(f => f.type === "detach"));
    expect(h.log.frames.filter(f => f.type === "release-size" || f.type === "detach").map(f => f.type))
      .toEqual(["release-size", "detach"]);

    const before = h.pictures.length;
    h.terminal(h.world, h.agent_key);
    sit();
    expect(h.grids[1]).toMatchObject({ ...panel, runs: h.grids[0]!.runs });
    await until(() => attaches().length === 2);
    expect(attaches()[1]).toMatchObject(panel);
    const matching = liveGrid === panel;
    h.emit({ type: "pty-data", pane_id, data: matching ? cached : "stale 200x120 reflow", paint: true });
    await until(() => h.log.frames.filter(f => f.type === "pty-ack").length === 2);
    if (!matching) {
      await Bun.sleep(60);
      expect(h.pictures.slice(before)).toEqual(["desk.terminal.grid"]);
      expect(h.id()).toBeUndefined();
      h.emit({ type: "pty-data", pane_id, data: "\x1b[?2026h\x1b[2J\x1b[Hsecond visit\x1b[?2026l" });
    }
    const start = performance.now();
    await until(() => !!h.id());
    expect(performance.now() - start).toBeLessThan(250);
    expect(h.pictures.slice(before)).toEqual(matching ? ["desk.terminal.grid"] : ["desk.terminal.grid", "desk.terminal.rows"]);
  });
}

test("verified mirror keeps its host grid and still accepts a verified insertion", async () => {
  await using h = await setup({ terminalMirror: true, geometry: { ...defaultPty, fixed: true }, liveGrid: defaultPty });
  h.begin(); h.resize(panel.cols, panel.rows);
  await until(() => !!h.id());
  expect(h.log.frames.find(f => f.type === "attach")).toMatchObject({ ...defaultPty, keep_size: true });
  expect(h.grids[0]).toMatchObject({ ...defaultPty, fixed: true });
  expect(await h.insert("still here")).toBeTrue();
  expect(h.writes()).toMatchObject([{ type: "insert", text: "still here" }]);
  h.end();
  await until(() => h.roles().length === 3);
  expect(h.log.frames.some(f => f.type === "resize" || f.type === "release-size")).toBeFalse();
});

test("direct sizing sit on a resized-back cached desk holds stale replay behind the cached frame", async () => {
  await using h = await setup({ silentAttach: true, geometry: { cols: 200, rows: 120 } });
  h.begin();
  h.resize(132, 42);
  await until(() => h.log.frames.some(f => f.type === "attach" && f.cols === 132 && f.rows === 42));
  h.emit({ type: "pty-data", pane_id, data: "\x1b[?2026h\x1b[2J\x1b[Hfirst visit\x1b[?2026l" });
  await until(() => h.grids.length === 1 && !!h.id());

  // Stand up (releases size) and leave desk.
  h.end();
  h.terminal(h.world, null);
  await until(() => h.log.frames.some(f => f.type === "detach"));

  // Revisit: cached 132x42 paints immediately; host reverted to 200x120 on release-size, so attach resizes back and sends pane-geometry + stale replay.
  const attachesBefore = h.log.frames.filter(f => f.type === "attach").length;
  const picsBefore = h.pictures.length;
  h.terminal(h.world, h.agent_key);
  h.begin();
  h.resize(132, 42);
  expect(h.grids).toHaveLength(2);
  expect((h.grids[1]!.runs as unknown[][][])[0]![0]![1]).toBe("first visit");

  await until(() => h.log.frames.filter(f => f.type === "attach").length > attachesBefore);
  h.emit({ type: "pane-geometry", pane_id, cols: 132, rows: 42 });
  h.emit({ type: "pty-data", pane_id, data: "garbled reflow\r\n", replay: true });
  await Bun.sleep(60);
  // Cached picture stays steady; stale reflow never flashes.
  expect(h.pictures.slice(picsBefore)).toEqual(["desk.terminal.grid"]);
  h.emit({ type: "pty-data", pane_id, data: "\x1b[?2026h\x1b[2J\x1b[Hsecond visit\x1b[?2026l" });
  await until(() => !!h.id() && h.pictures.length === picsBefore + 2);
  // Same 132x42 cached desk updates via row patch rather than a full-grid rebuild.
  expect(h.pictures.slice(picsBefore)).toEqual(["desk.terminal.grid", "desk.terminal.rows"]);
});

test("revisiting a matching-size desk with redundant host pane-geometry skips the 450 ms resize hold", async () => {
  const geometry = { cols: 132, rows: 42 };
  await using h = await setup({ silentAttach: true, geometry, liveGrid: geometry });
  h.begin();
  h.resize(132, 42);
  await until(() => h.log.frames.some(f => f.type === "attach" && f.cols === 132 && f.rows === 42));
  h.emit({ type: "pane-geometry", pane_id, cols: 132, rows: 42 });
  h.emit({ type: "pty-data", pane_id, data: "ready screen\r\n", replay: true });
  await until(() => h.grids.length === 1 && !!h.id());

  // Leave desk without changing host size (132x42 stays 132x42).
  h.terminal(h.world, null);
  await until(() => h.log.frames.some(f => f.type === "detach"));

  // Revisit at same 132x42; host sends redundant pane-geometry + replay-only output (idle TUI).
  const attachesBefore = h.log.frames.filter(f => f.type === "attach").length;
  const start = performance.now();
  h.terminal(h.world, h.agent_key);
  h.begin();
  h.resize(132, 42);
  await until(() => h.log.frames.filter(f => f.type === "attach").length > attachesBefore);
  h.emit({ type: "pane-geometry", pane_id, cols: 132, rows: 42 });
  h.emit({ type: "pty-data", pane_id, data: "ready screen\r\n", replay: true });
  await until(() => !!h.id());
  // Must grant promptly without waiting for RESIZE_NO_REDRAW_MS (450 ms) and without rebuilding the grid.
  expect(performance.now() - start).toBeLessThan(250);
  expect(h.grids).toHaveLength(2);
});
