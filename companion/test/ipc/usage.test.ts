import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { usageReader } from "../../src/ipc/usage";
import { startFakeOvis } from "../fake-ovis";
import { testProfile } from "../profile";

const HOUR = 3_600_000;
// The host clock runs a day behind this PC.
const server = Date.now() - 24 * HOUR;
const iso = (offset: number) => new Date(server + offset).toISOString();
const limit = (fields: object = {}) => ({ kind: "week", scope: null, used_percent: 40, resets_at: iso(72 * HOUR), starts_at: null, ...fields });
const row = (fields: object = {}) => ({ id: "claude", key: "claude:secret-key", account: "me@example.com", plan: "max",
  problem: null, checked_at: iso(-60_000), windows: [limit()], ...fields });
const report = (...providers: object[]) => Response.json({ server_time: iso(0), providers });

async function withReader(usage: (request: Request) => Response | Promise<Response>,
  run: (reader: { read(id: string): Promise<void>; frames: Record<string, unknown>[]; owner: AbortController; requests: string[] }) => Promise<void>,
  timeout?: number) {
  const fake = await startFakeOvis({ runtime: "hc", steps: [] }, { usage });
  const owner = new AbortController();
  const frames: Record<string, unknown>[] = [];
  const reader = usageReader({ url: fake.url }, frame => frames.push(frame), owner.signal, timeout);
  try {
    await run({ read: id => reader({ type: "usage.read", id }), frames, owner, requests: fake.log.requests });
  } finally {
    owner.abort();
    await fake.close();
  }
}

async function plansFor(...providers: object[]) {
  let plans: unknown;
  await withReader(() => report(...providers), async ({ read, frames }) => {
    await read("u");
    plans = frames[0]!.plans;
  });
  return plans as Record<string, unknown>[];
}

test("a report names every provider, uses the host clock and carries no identity", async () => {
  await withReader(() => report(row({ read_on: "Private PC", windows: [
    limit(), limit({ kind: "session", scope: "Sonnet", used_percent: 90, resets_at: iso(-HOUR) }), limit({ kind: "month", resets_at: null }),
  ] })), async ({ read, frames, requests }) => {
    await read("u-1");
    expect(frames).toEqual([{ type: "usage.report", id: "u-1", plans: [{ provider: "claude", plan: "max", age_ms: 60_000, windows: [
      { kind: "session", scope: "Sonnet", used_percent: 90, resets_in_ms: 0 },
      { kind: "week", used_percent: 40, resets_in_ms: 72 * HOUR },
      { kind: "month", used_percent: 40 },
    ] }] }]);
    expect(requests).toEqual(["GET /api/usage?providers=claude%2Ccodex%2Ccursor%2Ccopilot%2Cgrok%2Cantigravity%2Copencode"]);
    expect(JSON.stringify(frames)).not.toMatch(/@|secret|Private/);
  });
});

test("text is sanitized and bounded, percents are clamped and unknown rows are dropped", async () => {
  const [plan, email, none, ...rest] = await plansFor(
    row({ plan: `\x1b[31mPro‮\n${"x".repeat(100)}`, problem: "new-problem", windows: [
      limit({ used_percent: 140 }), limit({ used_percent: -5, scope: "me@example.com" }), limit({ used_percent: Number.NaN }),
      limit({ kind: "year" }), ...Array.from({ length: 30 }, () => limit({ used_percent: 1 })),
    ] }),
    row({ id: "codex", plan: "me@example.com", checked_at: null }),
    row({ id: "opencode", plan: null, recorded: { by: "omp", stale: true, signed_in: true } }),
    row({ id: "kimi", plan: null, recorded: { by: "omp", stale: true, signed_in: true } }),
    row({ id: "someone-new" }),
  );
  expect(plan!.plan).toBe(`Pro ${"x".repeat(36)}`);
  expect(plan!.problem).toBe("failed");
  const windows = plan!.windows as Record<string, unknown>[];
  expect(windows).toHaveLength(16);
  expect(windows[0]!.used_percent).toBe(100);
  expect(email).toEqual({ provider: "codex", windows: [{ kind: "week", used_percent: 40, resets_in_ms: 72 * HOUR }] });
  expect(none).toMatchObject({ provider: "opencode", problem: "stale" });
  expect(rest).toEqual([]);
  expect(await plansFor(row({ windows: [limit({ scope: "me@example.com" })] })))
    .toMatchObject([{ windows: [{ scope: "Some models" }] }]);
  expect(await plansFor(...Array(40).fill(row()))).toHaveLength(32);
});

test("rows of one account collapse to the healthy one, then the freshest", async () => {
  const same = (fields: object) => row({ same_account: "a", ...fields });
  expect(await plansFor(
    same({ problem: "failed", checked_at: iso(0), windows: [limit({ used_percent: 1 })] }),
    row({ id: "codex", same_account: "a" }),
    same({ checked_at: iso(-2 * HOUR), windows: [limit({ used_percent: 2 })] }),
    same({ checked_at: iso(-HOUR), windows: [limit({ used_percent: 3 })] }),
    row(), row(),
  )).toMatchObject([
    { provider: "claude", windows: [{ used_percent: 3 }] }, { provider: "codex" }, { provider: "claude" }, { provider: "claude" },
  ]);
});

test("a host without server_time falls back to this PC's clock", async () => {
  await withReader(() => Response.json({ providers: [row({ checked_at: null,
    windows: [limit({ resets_at: new Date(Date.now() + HOUR).toISOString() })] })] }), async ({ read, frames }) => {
    await read("u");
    const [plan] = frames[0]!.plans as { windows: { resets_in_ms: number }[] }[];
    expect(Math.abs(plan!.windows[0]!.resets_in_ms - HOUR)).toBeLessThan(5000);
  });
});

test("refusals, old hosts, bad replies and slow hosts give an empty report with an error", async () => {
  const replies: [string, () => Response | Promise<Response>][] = [
    ["denied", () => Response.json({ error: { code: "read_only" } }, { status: 403 })],
    ["unavailable", () => new Response(null, { status: 404 })],
    ["unavailable", () => Response.json({ providers: "private" })],
    ["unavailable", () => new Promise<Response>(() => {})],
  ];
  for (const [error, reply] of replies) {
    await withReader(reply, async ({ read, frames }) => {
      await read("u");
      expect(frames).toEqual([{ type: "usage.report", id: "u", plans: [], error }]);
    }, 100);
  }
  const frames: object[] = [];
  await usageReader(null, frame => frames.push(frame), new AbortController().signal)({ type: "usage.read", id: "u" });
  expect(frames).toEqual([{ type: "usage.report", id: "u", plans: [], error: "unavailable" }]);
});

test("one host read serves overlapping requests, and repeated or malformed ids get nothing", async () => {
  const gate = Promise.withResolvers<void>();
  await withReader(() => gate.promise.then(() => report(row())), async ({ read, frames, requests }) => {
    const reads = [read("a"), read("a"), read("b"), read("bad/id"), read("")];
    gate.resolve();
    await Promise.all(reads);
    await read("a");
    expect(frames.map(frame => frame.id)).toEqual(["a", "b"]);
    expect(requests).toHaveLength(1);
    await read("c");
    expect(requests).toHaveLength(2);
  });
});

test("nothing is sent after the link ends", async () => {
  await withReader(() => new Promise<Response>(() => {}), async ({ read, frames, owner }) => {
    const pending = read("a");
    owner.abort();
    await pending;
    await read("b");
    expect(frames).toEqual([]);
  });
});

test("the companion answers usage.read over the link", async () => {
  const fake = await startFakeOvis({ runtime: "hc", steps: [] }, { requireToken: true, usage: () => report(row()) });
  const dir = await mkdtemp(`${tmpdir()}/world-usage-`);
  await Bun.write(`${dir}/ovis-world/config.json`, JSON.stringify({ url: fake.url, token_env: "OVIS_TOKEN", transcribe_via: "off" }));
  const child = Bun.spawn([process.execPath, `${import.meta.dir}/../../src/main.ts`], {
    env: { ...testProfile(dir), OVIS_TOKEN: fake.token }, stdout: "pipe", stderr: "pipe",
  });
  try {
    const { value } = await child.stdout.getReader().read();
    const [, , port, token] = new TextDecoder().decode(value).trim().split(" ");
    const ws = new WebSocket(`ws://127.0.0.1:${port}`);
    const send = (type: string, data = {}) => ws.send(JSON.stringify({ v: 1, type, ...data }));
    const reply = Promise.withResolvers<Record<string, unknown>>();
    ws.onopen = () => send("hello", { token, protocol: "ovis-world-ipc", major: 1, minor: 0, game_version: "test" });
    ws.onmessage = ({ data }) => {
      const frame = JSON.parse(data);
      if (frame.type === "welcome") send("usage.read", { id: "u-1" });
      if (frame.type === "usage.report") reply.resolve(frame);
    };
    expect(await reply.promise).toMatchObject({ v: 1, id: "u-1", plans: [{ provider: "claude", plan: "max" }] });
    send("bye");
    expect(await child.exited).toBe(0);
    expect(await new Response(child.stderr).text()).toBe("");
  } finally {
    child.kill();
    await child.exited;
    await fake.close();
    await rm(dir, { recursive: true });
  }
});
