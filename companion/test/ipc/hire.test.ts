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
      if (frame.type === "link.state" && frame.state === "connected") frame.id = "ready";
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
    await wait("ready");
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
