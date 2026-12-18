import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import type { MachineRoster } from "../../src/ovis/protocol";
import { startFakeOvis } from "../fake-ovis";
import { snapshot } from "../fake-ovis/scenario";

function remote(): MachineRoster["machines"][number] {
  const session = snapshot([], 1);
  const empty = { ...session.workspaces[0]!, workspace_id: "empty", label: "\x1b[31mSky\u202e chart", tab_count: 0 };
  session.workspaces = [empty, { ...empty, workspace_id: "private", number: 2, label: "/private/path" },
    { ...empty, workspace_id: "hc-other" }, { ...empty, workspace_id: "ovis-hidden" }];
  session.tabs = [];
  return { id: "sky", name: "Sky", kind: "ssh", enabled: true, state: "connected", error: null, snapshot: session };
}

async function withGame(options: Parameters<typeof startFakeOvis>[1], run: (game: {
  fake: Awaited<ReturnType<typeof startFakeOvis>>;
  send(type: string, data?: object): void;
  wait(id: string): Promise<Record<string, unknown>>;
}) => Promise<void>) {
  const fake = await startFakeOvis({ runtime: "hc", steps: [] }, { ...options, requireToken: true });
  const dir = await mkdtemp(`${tmpdir()}/world-hire-`);
  await Bun.write(`${dir}/ovis-world/config.json`, JSON.stringify({ url: fake.url, token_env: "OVIS_TOKEN", transcribe_via: "off" }));
  const child = Bun.spawn([process.execPath, `${import.meta.dir}/../../src/main.ts`], {
    env: { XDG_CONFIG_HOME: dir, OVIS_TOKEN: fake.token }, stdout: "pipe", stderr: "pipe",
  });
  try {
    const { value } = await child.stdout.getReader().read();
    const [, , port, token] = new TextDecoder().decode(value).trim().split(" ");
    const ws = new WebSocket(`ws://127.0.0.1:${port}`);
    const send = (type: string, data = {}) => ws.send(JSON.stringify({ v: 1, type, ...data }));
    ws.onopen = () => send("hello", { token, protocol: "ovis-world-ipc", major: 1, minor: 0, game_version: "test" });
    const messages: Record<string, unknown>[] = [];
    ws.onmessage = ({ data }) => {
      const frame = JSON.parse(data);
      if (frame.type === "heartbeat" && !frame.id) send("heartbeat");
      if (frame.type === "link.state") frame.id = frame.state;
      if (frame.type === "world.snapshot" && frame.rev > 0) frame.id = "joined";
      messages.push(frame);
    };
    async function wait(id: string) {
      for (let i = 0; i < 300; i++) {
        const response = messages.find(m => m.id === id);
        if (response) return response;
        await Bun.sleep(5);
      }
      throw new Error(`No response for ${id}`);
    }
    await wait("connected");
    await run({ fake, send, wait });
    send("bye");
    expect(await child.exited).toBe(0);
    expect(await new Response(child.stderr).text()).toBe("");
    expect(JSON.stringify(messages.filter(m => String(m.type).startsWith("hire.")))).not.toContain(fake.token!);
  } finally {
    child.kill();
    await child.exited;
    await fake.close();
    await rm(dir, { recursive: true });
  }
}

const choice = { machine_id: "sky", workspace_id: "empty", kind: "codex" };
const agents = () => [{ kind: "codex", label: "Codex" }];
const started = { workspace_id: "empty", pane_id: "t12", agent_started: true };

test("one confirmation creates one remote tab, even with concurrent and replayed frames", async () => {
  const body = Promise.withResolvers<unknown>();
  const reply = Promise.withResolvers<Response>();
  await withGame({ machines: () => ({ machines: [remote()] }), agents,
    async createTab(_, request) {
      body.resolve(await request.json());
      return reply.promise;
    },
  }, async ({ fake, send, wait }) => {
    send("hire.options", { id: "list" });
    await wait("list");
    const request = { id: "once", ...choice, first_message: "Private task\n\tcheck the sky" };
    send("hire.create", request);
    send("hire.create", request);
    send("hire.create", { ...request, id: "double" });
    expect(await wait("double")).toEqual({ v: 1, type: "hire.result", id: "double", status: "unavailable" });
    expect(await body.promise).toEqual({ workspace_id: "empty", agent: { kind: "codex" }, first_message: request.first_message });
    reply.resolve(Response.json({ ...started, first_message: { id: "q", held: "first_message_unattended" } }));
    expect(await wait("once")).toEqual({ v: 1, type: "hire.result", id: "once", status: "started", ...choice,
      pane_id: "t12", message_state: "held" });
    send("hire.options", { id: "next" });
    await wait("next");
    send("hire.create", request);
    send("hire.create", { ...request, id: "double" });
    send("heartbeat", { id: "after" });
    await wait("after");
    expect(fake.log.requests.filter(r => r.startsWith("POST"))).toEqual(["POST /api/machines/sky/tab/create"]);
    expect(fake.log.frames.every(f => f.type === "role" && f.mode === "observe" || f.type === "ping")).toBeTrue();
  });
});

test("report only confirmed tabs and distinguish message failure from launch failure or timeout", async () => {
  const error = { code: "internal", message: "raw private failure" };
  const local = { machine_id: "local", workspace_id: "w", kind: "codex" };
  const tab = { ...started, workspace_id: "w" };
  const confirmed = { status: "started", ...local, pane_id: tab.pane_id };
  const unknown = { status: "unknown", message_state: "unknown" };
  let response: Response;
  const posts: unknown[] = [];
  await withGame({ agents, async createTab(_, req) {
    posts.push(await req.json());
    return response;
  } }, async ({ fake, send, wait }) => {
    async function check(id: string, reply: Response, result: object, text = "Private task") {
      send("hire.options", { id: `list-${id}` });
      await wait(`list-${id}`);
      response = reply;
      const message = text ? { first_message: text } : {};
      send("hire.create", { id, ...local, ...message });
      expect(await wait(id), id).toEqual({ v: 1, type: "hire.result", id, ...result });
      expect(posts.splice(0)).toEqual([{ workspace_id: "w", agent: { kind: "codex" }, ...message }]);
    }
    await check("no-message", Response.json(tab), confirmed, "");
    await check("queued", Response.json({ ...tab, first_message: { id: "q" } }),
      { ...confirmed, message_state: "queued" }, "x".repeat(20_000));
    await check("failed-message", Response.json({ ...tab, first_message: { error } }), { ...confirmed, message_state: "failed" });
    await check("failed-launch", Response.json({ ...tab, agent_started: false, error, first_message: null }),
      { ...confirmed, status: "failed", message_state: "failed" });
    await check("old-bridge", Response.json(tab), { ...confirmed, message_state: "unknown" });
    await check("wrong-workspace", Response.json(started), unknown);
    await check("no-pane", Response.json({ ...tab, pane_id: "" }), unknown);
    await check("timeout", Response.json({ error }, { status: 504 }), unknown);
    await check("lost", new Response("raw private failure", { status: 502 }), unknown);
    await check("refused", Response.json({ error }, { status: 403 }), { status: "denied" });
    await check("malformed", Response.json({ ...tab, first_message: "raw private failure" }), { ...confirmed, message_state: "unknown" });
    expect(fake.log.requests.filter(r => r.startsWith("POST"))).toEqual(Array(11).fill("POST /api/tab/create"));
  });
});

test("create rejects forged fields, stale choices and loss of drive up to dispatch", async () => {
  let pc = remote();
  let watch = false;
  let harness = { ...agents()[0]!, installed: true };
  let disconnect = false;
  await withGame({ machines: () => ({ machines: [pc] }), role: () => watch ? "watch" : "drive",
    agents: () => {
      if (disconnect) pc.state = "disconnected";
      return [harness];
    },
  }, async ({ fake, send, wait }) => {
    async function check(id: string, change: () => void, fields = {}, status = "unavailable") {
      pc = remote();
      watch = disconnect = false;
      harness = { ...agents()[0]!, installed: true };
      send("hire.options", { id: `list-${id}` });
      expect((await wait(`list-${id}`)).machines).toHaveLength(1);
      change();
      send("hire.create", { id, ...choice, ...fields });
      expect(await wait(id)).toEqual({ v: 1, type: "hire.result", id, status });
      expect(fake.log.requests.filter(r => r.startsWith("POST")), id).toEqual([]);
    }
    await check("lost", () => { watch = true; }, {}, "denied");
    await check("offline", () => { pc.state = "disconnected"; });
    await check("watching", () => { pc.view_only = true; });
    await check("closed", () => { pc.snapshot!.workspaces.shift(); });
    await check("renamed", () => { pc.snapshot!.workspaces[0]!.label = "New"; });
    await check("uninstalled", () => { harness.installed = false; });
    await check("changed", () => { harness.kind = "pi"; });
    await check("other", () => {}, { workspace_id: "hc-other" });
    await check("not-offered", () => { harness.kind = "pi"; }, { kind: "pi" });
    await check("wrong-pc", () => {}, { machine_id: "local" });
    const invalid = [{ args: ["--arg"] }, { env: {} }, { cwd: "/path" }, { agent: { kind: "pi" } },
      { first_message_connection: "page" }, { first_message: null }, { first_message: "\r\t " },
      { first_message: "x\u009b" }, { first_message: "x".repeat(19_999) + "🌙" }];
    for (const [i, fields] of invalid.entries()) await check(`invalid-${i}`, () => {}, fields, "denied");
    await check("mid-read", () => { disconnect = true; });
    pc = remote();
    disconnect = false;
    send("hire.options", { id: "before-drop" });
    expect((await wait("before-drop")).machines).toHaveLength(1);
    fake.drop(1012);
    await wait("reconnecting");
    send("hire.create", { id: "stale", ...choice });
    expect((await wait("stale")).status).toBe("unavailable");
    expect(fake.log.requests.filter(r => r.startsWith("POST"))).toEqual([]);
  });
});

test("two empty machines retain separate catalogs even without agent rows in the mirror", async () => {
  const local = { ...remote(), id: "local", name: "Home", kind: "local" as const, snapshot: snapshot([], 1) };
  await withGame({ machines: () => ({ machines: [local, remote(), { ...remote(), id: "off", state: "disconnected" }] }),
    agents: id => id === "local" ? [{ kind: "pi", label: "Pi" }] : agents(),
  }, async ({ fake, send, wait }) => {
    // Whichever empty roster arrives first must retain its own drive flag on join.
    expect((await wait("joined")).machines).toMatchObject({
      local: { freshness: "live", drive: true }, sky: { freshness: "live", drive: true }, off: { drive: false },
    });
    send("hire.options", { id: "both" });
    expect((await wait("both")).machines).toEqual([
      { id: "local", name: "Home", workspaces: [{ id: "w", name: "Observatory" }], agents: [{ kind: "pi", label: "Pi" }] },
      { id: "sky", name: "Sky", workspaces: [{ id: "empty", name: "Sky chart" }, { id: "private", name: "Workspace 2" }], agents: agents() },
    ]);
    send("hire.create", { id: "mixed", ...choice, kind: "pi" });
    expect((await wait("mixed")).status).toBe("unavailable");
    expect(fake.log.requests.filter(r => r.startsWith("POST"))).toEqual([]);
  });
});

test("hire lists only live drive choices, including empty remote workspaces, on demand", async () => {
  const machine = remote();
  let watcher = false;
  await withGame({
    role: () => watcher ? "watch" : "drive",
    machines: () => ({ machines: [machine, { ...machine, id: "off", state: "disconnected" }] }),
    agents: id => id === "sky" ? [
      { kind: "codex", label: "Codex" }, { kind: "pi", label: "/private/path", installed: true },
      { kind: "claude", label: "Claude", installed: false }, { kind: "unknown", label: "Unknown", installed: true },
    ] : [],
  }, async ({ fake, send, wait }) => {
    const before = fake.log.requests.length;
    expect(fake.log.requests.some(r => r.endsWith("/agents"))).toBeFalse();
    send("hire.options", { id: "choices" });
    expect(await wait("choices")).toEqual({ v: 1, type: "hire.catalog", id: "choices", machines: [{
      id: "sky", name: "Sky", workspaces: [{ id: "empty", name: "Sky chart" }, { id: "private", name: "Workspace 2" }],
      agents: [{ kind: "codex", label: "Codex" }, { kind: "pi", label: "pi" }],
    }] });
    expect(fake.log.requests.slice(before).sort()).toEqual(["GET /api/health", "GET /api/machines",
      "GET /api/machines/sky/agents", "GET /api/machines/sky/session/passive"]);
    machine.view_only = true;
    send("hire.options", { id: "view" });
    expect((await wait("view")).machines).toEqual([]);
    watcher = true;
    send("hire.options", { id: "watch" });
    expect(await wait("watch")).toEqual({ v: 1, type: "hire.catalog", id: "watch", machines: [], error: "denied" });
    expect(fake.log.requests.filter(r => r.endsWith("/agents"))).toHaveLength(1);
    expect(fake.log.requests.some(r => r.startsWith("POST"))).toBeFalse();
  });
});
