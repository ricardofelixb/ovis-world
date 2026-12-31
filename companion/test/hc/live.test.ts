import { expect, test } from "bun:test";
import { chmod, mkdir, symlink, writeFile } from "node:fs/promises";
import { basename, join } from "node:path";
import { hcCard } from "../../src/hc/card";
import { connectHc, type HcChannel } from "../../src/hc/client";
import { exec } from "../../src/hc/exec";
import { hcFiles } from "../../src/hc/files";
import { hcPulls } from "../../src/hc/pulls";
import { hcDesk, type HcTerminals } from "../../src/hc/terminal";
import { hcHire } from "../../src/hc/hire";
import { hcPreviews } from "../../src/hc/preview";
import { focusedTerminal } from "../../src/terminal/focus";
import type { Send } from "../../src/ipc/server";
import { discoverHc } from "../../src/hc/discovery";
import { stubEngine, until } from "../voice/fake-engine";
import { HcRoster, type Machine, type Terminal, type TerminalSnapshot } from "../../src/hc/roster";
import { hcTarget } from "../../src/platform/hc";
import { emptyWorld, reduce } from "../../src/model";

const root = process.env.OVIS_HC_LIVE_ROOT;

async function scratchCore(program: string | null = "sleep") {
  const { HC_SESSION, HC_SOCKET, HC_TERMINAL_ID, XDG_RUNTIME_DIR, XDG_CONFIG_HOME, XDG_STATE_HOME } = process.env;
  if (!root?.startsWith("/tmp/ovis-hc.") || HC_SESSION !== basename(root) || HC_SOCKET !== undefined || HC_TERMINAL_ID !== undefined
    || (program === null && process.env.PATH?.split(":")[0] !== join(root, "bin"))
    || XDG_RUNTIME_DIR !== join(root, "run") || XDG_CONFIG_HOME !== join(root, "config") || XDG_STATE_HOME !== join(root, "state")) {
    throw new Error("Run this test with tools/hc-live.sh to isolate the core");
  }
  const target = hcTarget(undefined);
  if (target.kind !== "socket" || target.path !== join(XDG_RUNTIME_DIR, "herdr-core", `${HC_SESSION}.sock`)) {
    throw new Error("Refusing to connect outside the scratch hc session");
  }

  const sleep = Bun.which("sleep"), executable = program && Bun.which(program);
  if (!sleep || (program && !executable)) throw new Error(`Missing scratch core fixture executable: ${program ?? "sleep"}`);
  const pi = join(root, "bin", "pi");
  if (executable) await symlink(executable, pi);
  const signal = AbortSignal.timeout(17_000);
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
    new HcRoster("local", hc.core.name, event => { world = reduce(world, event).model; }).start(subscribed, machines);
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
    observed = discoverHc(() => target, owner.signal, event => { world = reduce(world, event).model; },
      next => { state = next; });
    await until(() => state === "connected");
    const row = ({ address }: Terminal) => world.agents[`conv:local:${address}`];
    expect(row(lead)).toMatchObject({ workspaceId: "space:garden", workspaceLabel: "Garden" });
    expect(row(deskMate)).toMatchObject({ workspaceId: "space:garden", workspaceLabel: "Garden" });
    expect(row(helper)).toMatchObject({ parentKey: row(lead)?.key, workspaceId: "space:garden" });
    expect(row(shell)).toBeUndefined();
    expect(row(labeled)).toMatchObject({ workspaceId: "space:shed", workspaceLabel: "Shed" });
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
  image(png: Uint8Array): Promise<void>;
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
    const card = hcCard(() => scope, "off", focus, frame => frames.push(frame), owner.signal,
      () => world, () => {}, stubEngine());
    card.focus(key);
    watching = discoverHc(() => target, owner.signal, event => {
      world = reduce(world, event).model;
      focus(world, key);
      card.sync();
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
    const image = async (png: Uint8Array) => {
      const agent_key = key, clip_id = 1, input_id = focus.inputId(key)!;
      card.action({ type: "image.begin", agent_key, input_id, clip_id });
      card.action({ type: "image.paste", id: clip_id, png });
      const result = () => frames.find(f => f.type === "image.end");
      await until(result);
      expect(result()).toMatchObject({ clip_id, error: "" });
    };
    await run({ get, read, viewer, focus, key, paint, status, image });
  } finally {
    focus.dispose();
    owner.abort();
    try {
      await watching;
      if (terminal) await hc.call("terminal.kill", { terminal }, signal);
    } finally { hc.close(); }
  }
}

test.skipIf(!root)("files: streams exact text and binary bytes from released hc", async () => {
  const { root, target, pi, signal, hc } = await scratchCore();
  const owner = new AbortController(), frames: Parameters<Send>[0][] = [], chunks: Buffer[] = [];
  const cwd = join(root, "agent's folder");
  await mkdir(cwd);
  const text = Buffer.from("one 🌱\r\n" + "x".repeat(100 * 1024) + "\nlast line");
  const image = Buffer.from("89504e470d0a1a0a00ff", "hex");
  let world = emptyWorld(), scope: HcTerminals | undefined, watching: Promise<void> | undefined;
  const focus = focusedTerminal(hcDesk(() => scope), () => {}, () => false);
  try {
    const lead = await hc.call<Terminal>("terminal.run", { argv: [pi, "15"], cwd, no_parent: true }, signal);
    const agent_key = `conv:local:${lead.address}`;
    watching = discoverHc(() => target, owner.signal, event => {
      world = reduce(world, event).model;
      focus(world, agent_key);
    }, () => {}, next => { scope = next; });
    await until(() => focus.focusedAgent(agent_key));
    const files = hcFiles(() => scope, key => focus.focusedAgent(key), f => frames.push(f), owner.signal, c => chunks.push(c), () => false);
    const fixtures = [["- notes.txt", text, "text"], ["sample.png", image, "image"], ["empty.txt", Buffer.alloc(0), "text"]] as const;
    for (const [i, [name, bytes, kind]] of fixtures.entries()) {
      const path = join(cwd, name);
      await writeFile(path, bytes);
      const stream_id = i + 1;
      files.request({ type: "file.open", stream_id, agent_key, path: name });
      const find = (type: string) => frames.find(f => f.type === type && f.stream_id === stream_id);
      await until(() => find("file.info") || find("file.end"), 1000);
      expect(find("file.info") ?? find("file.end")).toMatchObject({ kind, path });
      files.request({ type: "file.read", stream_id });
      await until(() => find("file.end"), 1000);
      expect(find("file.end")).not.toHaveProperty("error");
      expect(chunks[i]?.subarray(16)).toEqual(bytes);
    }
  } finally { focus.dispose(); owner.abort(); await watching; hc.close(); }
}, 8000);

test.skipIf(!root)("pulls: released hc runs only the scratch gh in the room checkout", async () => {
  const { root, pi, signal, hc } = await scratchCore();
  const owner = new AbortController(), frames: Parameters<Send>[0][] = [];
  try {
    const cwd = join(root, "room checkout");
    await mkdir(cwd);
    // Check the inherited PATH before allowing any gh invocation.
    const where = await exec(hc, { cwd }, ["sh", "-c", "command -v gh"], signal);
    expect(where.stdout.toString().trim()).toBe(join(root, "bin", "gh"));
    const lead = await hc.call<Terminal>("terminal.run", { argv: [pi, "15"], cwd, no_parent: true, labels: { "herdr.space": "fixture" } }, signal);
    const roster = new HcRoster("local", hc.core.name, () => {});
    roster.start({ seq: 0, terminals: [lead] }, []);
    const scope = { client: hc, roster };
    const pulls = hcPulls(() => scope, frame => frames.push(frame), owner.signal);
    const room = { machine_id: "local", workspace_id: "space:fixture" };
    pulls.request({ type: "prs.watch", rooms: [room], paused: false });
    await until(() => frames.find(f => f.type === "prs.board"), 1000);
    const cards = frames.find(f => f.type === "prs.board")?.cards as { id: string }[];
    expect(cards).toMatchObject([{ title: "Live room fixture", number: 12, state: "ready", full: true }]);
    pulls.request({ type: "prs.open", ...room, id: "fixture-open", card_id: cards[0]!.id, full: true });
    await until(() => frames.some(f => f.type === "prs.detail" && !f.reading), 1000);
    expect(frames.at(-1)).toMatchObject({ type: "prs.detail", id: "fixture-open", author: "fern", body: "Plain gh" });
    const argv = (await Bun.file(join(root, "gh-calls")).text()).trimEnd().split("\n");
    expect(argv).toEqual([cwd, "pr", "list", "--state", "open", "--limit", "500", "--json",
      "number,url,title,isDraft,reviewDecision,mergeStateStatus,statusCheckRollup", cwd, "pr", "view", "12", "--json",
      "number,url,title,isDraft,reviewDecision,mergeStateStatus,statusCheckRollup,state,author,headRefName,baseRefName,body,additions,deletions,changedFiles,createdAt"]);
  } finally { owner.abort(); hc.close(); }
}, 8000);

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

test.skipIf(!root)("image: put a PNG on the terminal's host and insert its path without submitting", async () => {
  await liveDesk(async ({ read, focus, key: agent_key, paint, image }) => {
    await paint(200, 120, true, "live fixture");
    focus.action({ type: "terminal.begin", agent_key, cols: 180, rows: 30 });
    await paint(180, 30, false, "live fixture");
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jGHsAAAAASUVORK5CYII=", "base64");
    await image(png);
    const path = async () => (await read()).match(/@(\/[^\s]+\/image\.png)\b/)?.[1];
    await until(path);
    expect(Buffer.from(await Bun.file((await path())!).arrayBuffer())).toEqual(png);
    expect(await read()).not.toContain("got:");
    focus.action({ type: "terminal.key", agent_key, input_id: focus.inputId(agent_key)!, key: "Enter", text: "", shift: false, alt: false, ctrl: false });
    await until(async () => (await read()).includes("got:@"));
  });
}, 10000);

async function withDiscovery(target: Parameters<typeof discoverHc>[0], run: (scope: HcTerminals, world: () => ReturnType<typeof emptyWorld>) => Promise<void>) {
  const owner = new AbortController();
  let world = emptyWorld();
  let scope: HcTerminals | undefined;
  const watching = discoverHc(target, owner.signal, event => {
    world = reduce(world, event).model;
  }, () => {}, value => { scope = value; });
  try { await until(() => scope, 3000); await run(scope!, () => world); }
  finally { owner.abort(); await watching; }
}

const report = (state: string) => String.raw`printf '\033]7501;state=${state}:app=pi\007'`;

test.skipIf(!root)("talk: send one recording to a live agent and see its turn advance", async () => {
  const { root, target, pi, signal, hc } = await scratchCore(null);
  const owner = new AbortController();
  try {
    await Bun.write(pi, `#!/bin/sh\n${report("idle")}\nwhile IFS= read -r line; do\n  ${report("working")}\n  printf '%s\\n' "$line" >> take\n  ${report("done")}\ndone\n`);
    await chmod(pi, 0o700);
    const { address } = await hc.call<Terminal>("terminal.run", { argv: [pi], cwd: root, no_parent: true }, signal);
    await withDiscovery(() => target, async (scope, world) => {
      const agent_key = `conv:local:${address}`;
      await until(() => world().agents[agent_key]?.attention === "idle");
      const agent = world().agents[agent_key]!;
      const turn = scope.roster.terminalFor(agent)?.turn ?? 0;
      const frames: Parameters<Send>[0][] = [];
      const card = hcCard(() => scope, "offline", focusedTerminal(hcDesk(() => scope), () => {}, () => false),
        frame => frames.push(frame), owner.signal, world, () => {}, stubEngine(),
        { availableLocal: () => true, transcribeLocal: async () => "Check the clock" });
      await until(() => card.enabled);
      const begin = { type: "talk.begin", agent_key, stamp: agent.previewStamp!, clip_id: 1 } as const;
      const clip = { type: "voice.clip", id: 1, wav: new Uint8Array() } as const;
      card.action(begin); card.action(clip); card.action(clip);
      const receipt = () => frames.find(f => f.type === "voice.end");
      await until(receipt, 8000);
      expect(receipt()).toMatchObject({ clip_id: 1, error: "" });
      card.action(begin); card.action(clip);
      await until(() => (scope.roster.terminalFor(agent)?.turn ?? 0) > turn);
      expect(await Bun.file(join(root, "take")).text()).toBe("Check the clock\n");
    });
  } finally { owner.abort(); hc.close(); }
}, 14000);

test.skipIf(!root)("preview: released hc reads the verified transcript, or the redacted live screen", async () => {
  const { root, target, pi, signal, hc } = await scratchCore("sh");
  try {
    const { address } = await hc.call<Terminal>("terminal.run", { argv: [pi, "-c",
      `printf '● Visible answer.\\nignore ghp_fake_secret\\n─────\\n'; ${report("working")}; ${report("done")}; sleep 15`,
      "--session", "fixture"], cwd: root, no_parent: true }, signal);
    await withDiscovery(() => target, async (scope, world) => {
      const frames: Parameters<Send>[0][] = [];
      const read = hcPreviews(() => scope, frame => { frames.push(frame); }, signal, world);
      const agent_key = `conv:local:${address}`;
      await until(() => world().agents[agent_key]?.attention === "done");
      await read({ id: "live", agent_key });
      expect(frames).toMatchObject([{ type: "desk.preview", text: "Visible answer.", final: true }]);
      const folder = `--${root.slice(1).replaceAll("/", "-")}--`;
      const transcript = [
        { role: "user", content: [{ type: "text", text: "Check the dial" }] },
        { role: "assistant", content: [{ type: "text", text: "The dial works.\n```sh\necho code\n```" }] },
      ].map(message => JSON.stringify({ type: "message", message })).join("\n");
      await Bun.write(join(root, "home", ".pi", "agent", "sessions", folder, "session_fixture.jsonl"), transcript);
      await read({ id: "transcript", agent_key });
      expect(frames.at(-1)).toMatchObject({ type: "desk.preview", id: "transcript", prompt: "Check the dial", text: "The dial works.", final: true });
    });
  } finally { hc.close(); }
}, 8000);

test.skipIf(!root)("hire: browse, assign and dismiss a live stand-in in a Herdr space", async () => {
  const { root, target, pi, signal, hc } = await scratchCore(null);
  try {
    // Pretend to be a ready Pi; record exactly what the fake program receives over its PTY.
    await Bun.write(pi, `#!/bin/sh\n${report("working")}\n${report("done")}\nwhile IFS= read -r line; do printf '%s\\n' "$line" >> assignment; done\n`);
    await chmod(pi, 0o700);
    const name = "herdr-app";
    // Fixture setup stands in for Herdr; World must leave this document alone.
    await hc.call("doc.set", { name, version: 0, value: { spaces: [{ id: "garden", name: "Garden", folder: root, tabs: [] }] } }, signal);
    const before = await hc.call("doc.get", { name }, signal);
    await withDiscovery(() => target, async (scope, world) => {
      const actions = hcHire(() => scope, world);
      const { machines } = await actions.catalog(signal);
      expect(machines.find(m => m.id === "local")).toMatchObject({ workspaces: [{ id: "space:garden", name: "Garden" }],
        agents: expect.arrayContaining([{ kind: "pi", label: "Pi" }]) });
      expect(await actions.directories(signal, machines, { machine_id: "local", path: root })).toMatchObject({ path: root,
        directories: expect.arrayContaining(["bin", "home"]) });
      const receipt = await actions.hire(signal, machines, { machine_id: "local", workspace_id: "space:garden", kind: "pi", first_message: "Set the clock" });
      expect(receipt).toMatchObject({ status: "started", machine_id: "local", workspace_id: "space:garden", pane_id: expect.stringMatching(/^t/), kind: "pi", message_state: "sent" });
      const key = `conv:local:${receipt.pane_id}`;
      await until(() => world().agents[key]);
      expect(world().agents[key]).toMatchObject({ workspaceId: receipt.workspace_id, paneId: receipt.pane_id, agentKind: receipt.kind });
      const assignment = Bun.file(join(root, "assignment"));
      await until(() => assignment.exists());
      expect(await assignment.text()).toBe("Set the clock\n");
      expect(await actions.dismiss(signal, world().agents[key]!, () => true)).toBe("closed");
      await until(() => !world().agents[key]);
      expect(await hc.call("terminal.list", {}, signal)).toMatchObject({ terminals: [] });
      expect(await hc.call("doc.get", { name }, signal)).toEqual(before);
    });
  } finally { hc.close(); }
}, 16000);

test.skipIf(!root)("hire: a same-named template cannot replace the selected executable", async () => {
  const { root, target, signal, hc } = await scratchCore(null);
  try {
    const codex = join(root, "bin", "codex");
    await Bun.write(codex, "#!/bin/sh\nexec sleep 15\n");
    await chmod(codex, 0o700);
    const templates = join(root, "config", "herdr-core", "templates");
    await mkdir(templates, { recursive: true });
    await Bun.write(join(templates, "codex.md"), "---\ncommand: printf 'template boot\\n'; exec cat\nready: quiet\n---\nTemplate body.\n");
    await withDiscovery(() => target, async (scope, world) => {
      const actions = hcHire(() => scope, world);
      const { machines } = await actions.catalog(signal);
      const receipt = await actions.hire(signal, machines, { machine_id: "local", cwd: root, kind: "codex" });
      expect(receipt.status).toBe("started");
      const terminal = await hc.call<Terminal>("terminal.get", { terminal: receipt.pane_id }, signal);
      expect(terminal.argv).toEqual([codex, "--no-daemon"]);
    });
  } finally { hc.close(); }
}, 12000);
