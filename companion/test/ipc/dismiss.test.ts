import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import type { MachineRoster } from "../../src/ovis/protocol";
import { startFakeOvis } from "../fake-ovis";
import { snapshot, type Scenario } from "../fake-ovis/scenario";
import { testProfile } from "../profile";

async function withGame(
  scenario: Scenario,
  options: Parameters<typeof startFakeOvis>[1],
  run: (game: {
    fake: Awaited<ReturnType<typeof startFakeOvis>>;
    send(type: string, data?: object): void;
    wait(id: string): Promise<Record<string, unknown>>;
    agents(): Record<string, Record<string, unknown>>;
    messages: Record<string, unknown>[];
  }) => Promise<void>,
) {
  const fake = await startFakeOvis(scenario, { ...options, requireToken: true });
  const dir = await mkdtemp(`${tmpdir()}/world-dismiss-`);
  await Bun.write(`${dir}/ovis-world/config.json`, JSON.stringify({ url: fake.url, token_env: "OVIS_TOKEN", transcribe_via: "off" }));
  const child = Bun.spawn([process.execPath, `${import.meta.dir}/../../src/main.ts`], {
    env: { ...testProfile(dir), OVIS_TOKEN: fake.token }, stdout: "pipe", stderr: "pipe",
  });
  try {
    const { value } = await child.stdout.getReader().read();
    const [, , port, token] = new TextDecoder().decode(value).trim().split(" ");
    const ws = new WebSocket(`ws://127.0.0.1:${port}`);
    const send = (type: string, data = {}) => ws.send(JSON.stringify({ v: 1, type, ...data }));
    ws.onopen = () => send("hello", { token, protocol: "ovis-world-ipc", major: 1, minor: 0, game_version: "test" });
    const messages: Record<string, unknown>[] = [];
    let currentAgents: Record<string, Record<string, unknown>> = {};
    ws.onmessage = ({ data }) => {
      const frame = JSON.parse(data);
      if (frame.type === "heartbeat" && !frame.id) send("heartbeat");
      if (frame.type === "world.snapshot") {
        currentAgents = { ...frame.agents };
        if (frame.rev > 0) frame.id = "joined";
      } else if (frame.type === "world.patch") {
        for (const op of frame.ops) {
          if (op.collection !== "agents") continue;
          if (op.op === "put") currentAgents[op.key] = op.value;
          else if (op.op === "remove") delete currentAgents[op.key];
        }
      }
      if (frame.type === "link.state") frame.id = frame.state;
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
    await wait("joined");
    await run({ fake, send, wait, agents: () => currentAgents, messages });
    send("bye");
    expect(await child.exited).toBe(0);
    expect(await new Response(child.stderr).text()).toBe("");
    expect(JSON.stringify(messages.filter(m => String(m.type).startsWith("agent.dismiss")))).not.toContain(fake.token!);
  } finally {
    child.kill();
    await child.exited;
    await fake.close();
    await rm(dir, { recursive: true });
  }
}

const baseScenario: Scenario = {
  runtime: "hc",
  steps: [
    {
      at_ms: 0,
      roster: [
        { pane: "p1", conversation: "lead-1", status: "working" },
        { pane: "p2", conversation: "helper-1", status: "working", parent_pane_id: "p1" },
      ],
    },
  ],
};

test("happy-path dismiss closes pane and removes lead immediately with no away ghost", async () => {
  await withGame(baseScenario, {}, async ({ fake, send, wait, agents }) => {
    expect(agents()["conv:local:lead-1"]).toMatchObject({ freshness: "live", paneId: "p1", terminalId: "term-p1" });
    send("agent.dismiss", {
      id: "d-1", agent_key: "conv:local:lead-1", machine_id: "local", pane_id: "p1", terminal_id: "term-p1",
    });
    expect(await wait("d-1")).toEqual({ v: 1, type: "agent.dismiss.result", id: "d-1", status: "closed" });
    expect(fake.log.requests.filter(r => r.startsWith("POST"))).toEqual(["POST /api/pane/close"]);
    expect(agents()["conv:local:lead-1"]).toBeUndefined();
    // Subsequent roster update without the dismissed lead never resurrects an away ghost.
    send("heartbeat", { id: "after" });
    await wait("after");
    expect(agents()["conv:local:lead-1"]).toBeUndefined();
  });
});

test("watch role is denied without sending POST", async () => {
  let watch = false;
  await withGame(baseScenario, { role: () => watch ? "watch" : "drive" }, async ({ fake, send, wait, agents }) => {
    watch = true;
    send("agent.dismiss", {
      id: "d-watch", agent_key: "conv:local:lead-1", machine_id: "local", pane_id: "p1", terminal_id: "term-p1",
    });
    expect(await wait("d-watch")).toEqual({ v: 1, type: "agent.dismiss.result", id: "d-watch", status: "denied" });
    expect(fake.log.requests.filter(r => r.startsWith("POST"))).toEqual([]);
    expect(agents()["conv:local:lead-1"]).toMatchObject({ freshness: "live" });
  });
});

test("helper rejection and occupant mismatch return unavailable without closing", async () => {
  await withGame(baseScenario, {}, async ({ fake, send, wait, agents }) => {
    // Reject helpers even when matching all IDs.
    send("agent.dismiss", {
      id: "d-helper", agent_key: "conv:local:helper-1", machine_id: "local", pane_id: "p2", terminal_id: "term-p2",
    });
    expect(await wait("d-helper")).toEqual({ v: 1, type: "agent.dismiss.result", id: "d-helper", status: "unavailable" });

    // Reject mismatched terminal_id / pane_id / forged fields.
    send("agent.dismiss", {
      id: "d-wrong-term", agent_key: "conv:local:lead-1", machine_id: "local", pane_id: "p1", terminal_id: "term-wrong",
    });
    expect(await wait("d-wrong-term")).toEqual({ v: 1, type: "agent.dismiss.result", id: "d-wrong-term", status: "unavailable" });

    send("agent.dismiss", {
      id: "d-forged", agent_key: "conv:local:lead-1", machine_id: "local", pane_id: "p1", terminal_id: "term-p1", force: true,
    });
    expect(await wait("d-forged")).toEqual({ v: 1, type: "agent.dismiss.result", id: "d-forged", status: "denied" });

    expect(fake.log.requests.filter(r => r.startsWith("POST"))).toEqual([]);
    expect(agents()["conv:local:lead-1"]).toMatchObject({ freshness: "live" });
  });
});

test("fresh host verification catches occupant change before closing", async () => {
  const remoteSnap = snapshot([{ pane: "rp1", conversation: "sky-1", status: "idle" }], 1);
  const remoteMachine: MachineRoster["machines"][number] = {
    id: "sky", name: "Sky", kind: "address", enabled: true, state: "connected", error: null, snapshot: remoteSnap,
  };
  await withGame({ runtime: "hc", steps: [] }, {
    machines: () => ({ machines: [remoteMachine] }),
  }, async ({ fake, send, wait, agents }) => {
    for (let i = 0; i < 100 && !agents()["conv:sky:sky-1"]; i++) await Bun.sleep(5);
    expect(agents()["conv:sky:sky-1"]).toMatchObject({ freshness: "live", machineId: "sky", paneId: "rp1" });
    // Mutate host snapshot in-place without pushing a roster event so world() is stale
    // and fresh verification must detect the changed terminal_id before dispatching POST.
    remoteSnap.panes[0]!.terminal_id = "term-replaced";
    send("agent.dismiss", {
      id: "d-stale-host", agent_key: "conv:sky:sky-1", machine_id: "sky", pane_id: "rp1", terminal_id: "term-rp1",
    });
    expect(await wait("d-stale-host")).toEqual({ v: 1, type: "agent.dismiss.result", id: "d-stale-host", status: "unavailable" });
    expect(fake.log.requests.filter(r => r.startsWith("POST"))).toEqual([]);
  });
});

test("duplicate IDs are ignored and concurrent requests fail fast as unavailable", async () => {
  const body = Promise.withResolvers<unknown>();
  const reply = Promise.withResolvers<Response>();
  await withGame(baseScenario, {
    async closePane(_, req) {
      body.resolve(await req.json());
      return reply.promise;
    },
  }, async ({ fake, send, wait }) => {
    const req = {
      id: "d-once", agent_key: "conv:local:lead-1", machine_id: "local", pane_id: "p1", terminal_id: "term-p1",
    };
    send("agent.dismiss", req);
    send("agent.dismiss", req); // exact replay ignored
    send("agent.dismiss", { ...req, id: "d-concurrent" });
    expect(await wait("d-concurrent")).toEqual({ v: 1, type: "agent.dismiss.result", id: "d-concurrent", status: "unavailable" });
    expect(await body.promise).toEqual({ pane_id: "p1" });
    reply.resolve(Response.json({ ok: true }));
    expect(await wait("d-once")).toEqual({ v: 1, type: "agent.dismiss.result", id: "d-once", status: "closed" });
    // Replaying prior IDs after completion does nothing.
    send("agent.dismiss", req);
    send("agent.dismiss", { ...req, id: "d-concurrent" });
    send("heartbeat", { id: "done" });
    await wait("done");
    expect(fake.log.requests.filter(r => r.startsWith("POST"))).toEqual(["POST /api/pane/close"]);
  });
});

test("post-dispatch error mapping distinguishes denied, unavailable, unknown, and failed with no retry", async () => {
  let reply: Response = Response.json({ ok: true });
  await withGame(baseScenario, { closePane: () => reply }, async ({ fake, send, wait, agents }) => {
    const cases: [string, Response, string][] = [
      ["err-403", Response.json({ error: { code: "read_only" } }, { status: 403 }), "denied"],
      ["err-404", Response.json({ error: { code: "pane_not_found" } }, { status: 404 }), "unavailable"],
      ["err-410", new Response(null, { status: 410 }), "unavailable"],
      ["err-502", new Response("gateway error", { status: 502 }), "unknown"],
      ["err-504", Response.json({ error: { code: "timeout" } }, { status: 504 }), "unknown"],
      ["err-500", Response.json({ error: { code: "internal" } }, { status: 500 }), "failed"],
    ];
    for (const [id, response, expected] of cases) {
      reply = response;
      send("agent.dismiss", {
        id, agent_key: "conv:local:lead-1", machine_id: "local", pane_id: "p1", terminal_id: "term-p1",
      });
      expect(await wait(id), id).toEqual({ v: 1, type: "agent.dismiss.result", id, status: expected });
    }
    expect(fake.log.requests.filter(r => r.startsWith("POST"))).toEqual(Array(cases.length).fill("POST /api/pane/close"));
    expect(agents()["conv:local:lead-1"]).toMatchObject({ freshness: "live" });
  });
});

test("remote machine dismiss hits machine-scoped close endpoint and removes lead", async () => {
  const remoteSnap = snapshot([{ pane: "rp1", conversation: "sky-1", status: "idle" }], 1);
  const remoteMachine: MachineRoster["machines"][number] = {
    id: "sky", name: "Sky", kind: "address", enabled: true, state: "connected", error: null, snapshot: remoteSnap,
  };
  await withGame({ runtime: "hc", steps: [] }, {
    machines: () => ({ machines: [remoteMachine] }),
  }, async ({ fake, send, wait, agents }) => {
    for (let i = 0; i < 100 && !agents()["conv:sky:sky-1"]; i++) await Bun.sleep(5);
    expect(agents()["conv:sky:sky-1"]).toMatchObject({ freshness: "live", machineId: "sky", paneId: "rp1" });
    send("agent.dismiss", {
      id: "d-remote", agent_key: "conv:sky:sky-1", machine_id: "sky", pane_id: "rp1", terminal_id: "term-rp1",
    });
    expect(await wait("d-remote")).toEqual({ v: 1, type: "agent.dismiss.result", id: "d-remote", status: "closed" });
    expect(fake.log.requests.filter(r => r.startsWith("POST"))).toEqual(["POST /api/machines/sky/pane/close"]);
    expect(agents()["conv:sky:sky-1"]).toBeUndefined();
  });
});
