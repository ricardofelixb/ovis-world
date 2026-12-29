import { expect, test } from "bun:test";
import { symlink } from "node:fs/promises";
import { basename, join } from "node:path";
import { connectHc, type HcChannel } from "../../src/hc/client";
import { hcDesk, type HcTerminals } from "../../src/hc/terminal";
import { focusedTerminal } from "../../src/terminal/focus";
import type { Send } from "../../src/ipc/server";
import { discoverHc } from "../../src/hc/discovery";
import { until } from "../voice/fake-engine";
import { HcRoster, type Machine, type Terminal, type TerminalSnapshot } from "../../src/hc/roster";
import { hcTarget } from "../../src/platform/hc";
import { emptyWorld, reduce } from "../../src/model";

const root = process.env.OVIS_HC_LIVE_ROOT;

async function scratchCore(program = "sleep") {
  const { HC_SESSION, HC_SOCKET, HC_TERMINAL_ID, XDG_RUNTIME_DIR, XDG_CONFIG_HOME, XDG_STATE_HOME } = process.env;
  if (!root?.startsWith("/tmp/ovis-hc.") || HC_SESSION !== basename(root) || HC_SOCKET !== undefined || HC_TERMINAL_ID !== undefined
    || XDG_RUNTIME_DIR !== join(root, "run") || XDG_CONFIG_HOME !== join(root, "config") || XDG_STATE_HOME !== join(root, "state")) {
    throw new Error("Run this test with tools/hc-live.sh to isolate the core");
  }
  const target = hcTarget(undefined);
  if (target.kind !== "socket" || target.path !== join(XDG_RUNTIME_DIR, "herdr-core", `${HC_SESSION}.sock`)) {
    throw new Error("Refusing to connect outside the scratch hc session");
  }

  const sleep = Bun.which("sleep"), executable = Bun.which(program);
  if (!sleep || !executable) throw new Error(`The live fixture needs sleep and ${program} on PATH`);
  const pi = join(root, "pi");
  await symlink(executable, pi);
  const signal = AbortSignal.timeout(9000);
  const hc = await connectHc(target, signal);
  return { root, target, pi, sleep, signal, hc };
}

test.skipIf(!root)("connect: the live subscription matches terminal.list and seats only the agent", async () => {
  const { root, pi, sleep, signal, hc } = await scratchCore();
  const fixtures: string[] = [];
  try {
    for (const command of [pi, sleep]) {
      const { address } = await hc.call<Terminal>("terminal.run", { argv: [command, "15"], cwd: root, no_parent: true }, signal);
      fixtures.push(address);
    }
    const subscribed = await hc.stream<TerminalSnapshot & { channel: number }>("events.subscribe", {}, { data() {} });
    const { machines } = await hc.call<{ machines: Machine[] }>("machine.list", {}, signal);
    const listed = await hc.call<{ terminals: Terminal[] }>("terminal.list", {}, signal);
    const dimensions = (terminals: Terminal[]) => terminals.map(({ address, cols, rows }) => ({ address, cols, rows }));
    expect(dimensions(subscribed.terminals.filter(t => t.state === "live"))).toEqual(dimensions(listed.terminals));
    expect(listed.terminals.map(t => t.address)).toEqual(fixtures);
    let world = emptyWorld();
    new HcRoster("local", hc.core.name, event => { world = reduce(world, event, { readOnly: true }).model; }).start(subscribed, machines);
    expect(Object.keys(world.agents)).toEqual([`conv:local:${fixtures[0]}`]);
  } finally {
    try { await Promise.all(fixtures.map(terminal => hc.call("terminal.kill", { terminal }, signal))); }
    finally { hc.close(); }
  }
}, 8000);

test.skipIf(!root)("rooms: reads a live Herdr document and parent chain without changing placement", async () => {
  const { root, target, pi, sleep, signal, hc } = await scratchCore();
  const owner = new AbortController();
  let observed: Promise<void> | undefined;
  try {
    async function run(command: string, parent?: string, labels?: Terminal["labels"]) {
      return hc.call<Terminal>("terminal.run", {
        argv: [command, "15"], cwd: root, ...(parent ? { parent, no_notify: true } : { no_parent: true }), labels,
      }, signal);
    }
    const lead = await run(pi);
    const shell = await run(sleep, lead.address);
    const helper = await run(pi, shell.address, { "herdr.space": "shed" });
    const deskMate = await run(pi);
    const labeled = await run(pi, undefined, { "herdr.space": "shed", where: "Shed / Lab" });
    expect(shell.parent).toBe(lead.address);
    expect(helper.parent).toBe(shell.address);
    const name = "herdr-app";
    const value = { spaces: [{ id: "garden", name: "Garden", tabs: [{ id: "garden-tab", root: {
      type: "row", children: [lead, deskMate].map(t => ({ type: "block", content: { terminal: t.address } })),
    } }] }] };
    // Seed the scratch core as Herdr would, before starting the companion's read-only discovery.
    await hc.call("doc.set", { name, version: 0, value }, signal);
    const before = await hc.call<{ version: number; value: unknown }>("doc.get", { name }, signal);
    expect(before.version).toBeGreaterThan(0);
    let state: string | undefined, world = emptyWorld();
    observed = discoverHc(() => target, owner.signal, event => { world = reduce(world, event, { readOnly: true }).model; },
      next => { state = next; });
    await until(() => state === "connected");
    const row = ({ address }: Terminal) => world.agents[`conv:local:${address}`];
    expect(row(lead)).toMatchObject({ workspaceId: "garden", workspaceLabel: "Garden" });
    expect(row(deskMate)).toMatchObject({ workspaceId: "garden", workspaceLabel: "Garden" });
    expect(row(helper)).toMatchObject({ parentKey: row(lead)?.key, workspaceId: "garden" });
    expect(row(shell)).toBeUndefined();
    expect(row(labeled)).toMatchObject({ workspaceId: "shed", workspaceLabel: "Shed" });
    expect(await hc.call("doc.get", { name }, signal)).toEqual(before);
    const { terminals } = await hc.call<{ terminals: Terminal[] }>("terminal.list", {}, signal);
    expect(terminals.find(t => t.address === labeled.address)?.labels).toEqual(labeled.labels);
  } finally {
    owner.abort();
    await observed;
    hc.close();
  }
}, 8000);

async function liveDesk(run: (desk: {
  get(): Promise<Terminal>; read(): Promise<string>; viewer(): Promise<HcChannel>;
  focus: ReturnType<typeof focusedTerminal>; key: string;
  paint(cols: number, rows: number, fixed: boolean, text: string): Promise<void>;
  status(message: string): Promise<void>;
}) => Promise<void>) {
  const { root, target, pi, signal, hc } = await scratchCore("sh");
  const owner = new AbortController();
  let watching: Promise<void> | undefined;
  let terminal: string | undefined;
  let scope: HcTerminals | undefined;
  const frames: Parameters<Send>[0][] = [];
  const focus = focusedTerminal(hcDesk(() => scope), frame => { frames.push(frame); }, () => false);
  try {
    const { address } = await hc.call<Terminal>("terminal.run", { argv: [pi, "-c",
      `printf 'live fixture\\n'; while IFS= read -r line; do printf 'got:%s\\n' "$line"; done`],
      cwd: root, no_parent: true, size: { cols: 200, rows: 120 } }, signal);
    terminal = address;
    const key = `conv:local:${address}`;
    let world = emptyWorld();
    watching = discoverHc(() => target, owner.signal, event => {
      world = reduce(world, event, { readOnly: true }).model;
      focus(world, key);
    }, () => {}, connection => { scope = connection; });
    await until(() => world.agents[key]);
    const get = () => hc.call<Terminal>("terminal.get", { terminal }, signal);
    const read = async () => (await hc.call<{ text: string }>("terminal.read", { terminal }, signal)).text;
    const viewer = async () => {
      const { promise, resolve } = Promise.withResolvers<HcChannel>();
      const { cols, rows } = await get();
      await hc.stream("terminal.attach", { terminal, observe: false, cols, rows },
        { data() {} }, (_reply, channel) => resolve(channel));
      return promise;
    };
    const paint = (cols: number, rows: number, fixed: boolean, text: string) => until(() => frames.some(f =>
      f.type === "desk.terminal.grid" && f.cols === cols && f.rows === rows && Boolean(f.fixed) === fixed && JSON.stringify(f.runs).includes(text)));
    const status = (message: string) => until(() => frames.some(f => f.type === "desk.terminal.status" && f.message === message));
    await run({ get, read, viewer, focus, key, paint, status });
  } finally {
    focus.dispose();
    owner.abort();
    try {
      await watching;
      if (terminal) await hc.call("terminal.kill", { terminal }, signal);
    } finally { hc.close(); }
  }
}

test.skipIf(!root)("watch: paints the live PTY and follows a different viewer without resizing", async () => {
  await liveDesk(async ({ get, viewer, paint, status }) => {
    await paint(200, 120, true, "live fixture");
    expect(await get()).toMatchObject({ cols: 200, rows: 120 });
    const other = await viewer();
    other.resize(420, 132);
    await status("Unsupported terminal grid");
    expect(await get()).toMatchObject({ cols: 420, rows: 132 });
    other.resize(90, 25);
    await paint(90, 25, true, "live fixture");
    expect(await get()).toMatchObject({ cols: 90, rows: 25 });
    other.close();
  });
}, 10000);

test.skipIf(!root)("type: applies the seated and fullscreen sizes, then lets another viewer take over", async () => {
  await liveDesk(async ({ get, read, viewer, focus, key: agent_key, paint }) => {
    await paint(200, 120, true, "live fixture");
    focus.action({ type: "terminal.begin", agent_key, cols: 100, rows: 30 });
    await paint(100, 30, false, "live fixture");
    expect(await get()).toMatchObject({ cols: 100, rows: 30 });
    const input_id = focus.inputId(agent_key)!;
    expect(input_id).toBeTruthy();
    const enter = { type: "terminal.key", agent_key, input_id, key: "Enter", text: "", shift: false, alt: false, ctrl: false } as const;
    focus.action({ ...enter, key: "", text: "hello" });
    focus.action(enter);
    await until(async () => (await read()).includes("got:hello"));
    expect((await read()).match(/got:hello/g)).toHaveLength(1);
    for (const [cols, rows] of [[160, 50], [100, 30]] as const) {
      focus.action({ type: "terminal.resize", agent_key, cols, rows });
      await until(async () => { const size = await get(); return size.cols === cols && size.rows === rows; });
    }
    focus.action({ type: "terminal.end", agent_key });
    expect(focus.inputId(agent_key)).toBeUndefined();
    // hc returns to its headless grid when its last active viewer leaves.
    await paint(200, 120, true, "got:hello");
    expect(await get()).toMatchObject({ cols: 200, rows: 120 });
    const other = await viewer();
    other.resize(90, 25);
    await paint(90, 25, true, "got:hello");
    expect(await get()).toMatchObject({ cols: 90, rows: 25 });
    other.close();
  });
}, 10000);
