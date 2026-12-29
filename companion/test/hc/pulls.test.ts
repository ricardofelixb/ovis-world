import { expect, test } from "bun:test";
import { hcPulls, mapPull, mapPullDetails } from "../../src/hc/pulls";
import { connectHc } from "../../src/hc/client";
import { HcRoster, type Terminal } from "../../src/hc/roster";
import { readRooms } from "../../src/hc/rooms";
import type { Send } from "../../src/ipc/server";
import { fakeHc, rpc, type Request } from "../fake-hc";
import { until } from "../voice/fake-engine";

const params = (req?: Request) => req?.params as { on?: string; cwd?: string; argv?: string[] } | undefined;

function item(number: number, title = `Pull ${number}`) {
  return { number, title, url: `https://github.com/garden/tools/pull/${number}`, isDraft: false, reviewDecision: "", mergeStateStatus: "CLEAN", statusCheckRollup: [] };
}

test("mapping keeps plain gh facts, caps text, and does not expose unsupported rows", () => {
  const pending = { __typename: "CheckRun", status: "IN_PROGRESS", name: "build" };
  const failed = { __typename: "StatusContext", state: "ERROR", context: "lint" };
  const pull = { ...item(1, "a".repeat(300)), mergeStateStatus: "DIRTY", reviewDecision: "CHANGES_REQUESTED" };
  expect(mapPull({ ...pull, isDraft: true })?.status).toEqual({ state: "draft" });
  expect(mapPull({ ...pull, statusCheckRollup: [failed] })?.status).toEqual({ state: "blocked", reason: "checks_failed" });
  expect(mapPull(pull)?.status).toEqual({ state: "blocked", reason: "conflicts" });
  expect(mapPull({ ...item(1), statusCheckRollup: [pending] })?.status).toEqual({ state: "waiting", reason: "checks" });
  expect(mapPull({ ...item(1), statusCheckRollup: null })?.status).toEqual({ state: "waiting" });
  expect(mapPull(item(1))?.status).toEqual({ state: "ready" });
  expect(mapPull({ ...item(1), reviewDecision: "UNKNOWN" })?.status).toEqual({ state: "waiting" });
  expect(mapPull(pull)?.title).toHaveLength(120);
  expect(mapPull({ ...item(1), url: "https://name:secret@github.com/garden/tools/pull/1" })).toBeUndefined();
  expect(mapPullDetails({ ...pull, state: "OPEN", author: { login: "fern" }, body: "## Hello\n\n<!-- secret -->" + "x".repeat(7000),
    headRefName: "test", baseRefName: "main", additions: 1, changedFiles: 1, statusCheckRollup: [pending, failed] })).toMatchObject({
    author: "fern", head: "test", base: "main", additions: 1, files: 1, checks: { passed: 0, failed: 1, running: 1, names: ["lint"] },
  });
  const more = mapPullDetails({ ...pull, body: "**Hello**\n\n<!--hidden-->" + "x".repeat(7000) });
  expect(more?.body).toHaveLength(6000);
  expect(more?.body).not.toContain("hidden");
  expect(more).not.toHaveProperty("threads");
});

test("watches only visible hc checkouts, pages locally and validates held and missing cards", async () => {
  const frames: Parameters<Send>[0][] = [];
  const owner = new AbortController();
  let time = 0;
  let timers = new Map<() => void, number>();
  const clock = { now: () => time, wait(ms: number, run: () => void) { timers.set(run, time + ms); return () => { timers.delete(run); }; } };
  const advance = (ms: number) => {
    time += ms;
    const due = [...timers].filter(([, at]) => at <= time);
    for (const [run] of due) { timers.delete(run); run(); }
  };
  let remote: (req: Request, reply: (value: unknown, flags?: object) => void) => void = (_req, reply) => reply(Array.from({ length: 9 }, (_, i) => item(i + 1)));
  const fake = await fakeHc({ onCall(req, peer) {
    if (req.method !== "machine.exec") return;
    const reply = (value: unknown, flags = {}) => peer.write(rpc(req.id, {
      code: 0, stdout: Buffer.from(JSON.stringify(value)).toString("base64"), stderr: "", timed_out: false, truncated: false, ...flags,
    }));
    if (params(req)?.on) remote(req, reply);
    else reply([item(1, "Local")]);
    return true;
  } });
  try {
    const client = await connectHc({ kind: "socket", path: fake.path }, owner.signal);
    const roster = new HcRoster("local", "Local", () => {});
    const term = (address: string, cwd: string): Terminal => ({ address, argv: ["pi"], cwd, state: "live", created_ms: 1, pid: 1,
      labels: { "herdr.space": "room" }, foreground: { name: "pi", argv: ["pi"], cwd: "/not-starting-cwd" } });
    const doc = (folder: string) => readRooms({ spaces: [{ id: "room", folder, tabs: [] }] });
    roster.start({ seq: 0, terminals: [term("z", "/wrong"), term("a", "/local/checkout"), term("peer/p", "/wrong")] },
      [{ name: "peer", state: "connected" }], new Map([["peer", doc("/remote/checkout")]]));
    const scope = { client, roster };
    const { request, sync } = hcPulls(() => scope, frame => frames.push(frame), owner.signal, clock);
    const local = { machine_id: "local", workspace_id: "room" }, peer = { ...local, machine_id: "peer" };
    const watch = (rooms = [local, peer], paused = false) => request({ type: "prs.watch", rooms, paused, ahead: ["elsewhere"] });
    const board = (machine: string) => frames.findLast(f => f.type === "prs.board" && f.machine_id === machine);
    const say = (id: string, test: (f: Parameters<Send>[0]) => boolean) => until(() => frames.some(f => f.type === "prs.detail" && f.id === id && test(f)), 1000);
    watch([local, peer, { ...peer, workspace_id: "guessed" }]);
    await until(() => board("peer") && board("local"), 1000);
    expect(fake.calls.slice(1).map(r => [params(r)?.on, params(r)?.cwd])).toEqual([[undefined, "/local/checkout"], ["peer", "/remote/checkout"]]);
    expect(board("peer")).toMatchObject({ page: 0, pages: 2, more: 1, cards: Array.from({ length: 8 }, (_, i) => expect.objectContaining({ number: 9 - i, full: true })) });
    expect(board("local")).toMatchObject({ cards: [expect.objectContaining({ title: "Local" })] });
    const card = (board("peer")!.cards as { id: string }[])[0]!.id;
    watch([{ ...peer, page: 1 } as typeof peer]);
    expect(board("peer")).toMatchObject({ page: 1, cards: [expect.objectContaining({ number: 1 })] });
    const open = (id: string, card_id = card) => request({ type: "prs.open", id, card_id, ...peer, full: true });
    open("wrong-page");
    expect(fake.calls).toHaveLength(3);
    watch([peer]);
    let release: () => void = () => {};
    remote = (req, reply) => {
      expect(req.params).toMatchObject({ env: { GH_PROMPT_DISABLED: "1" }, timeout: 20, argv: ["gh", "pr", "view", "9", "--json", expect.any(String)] });
      release = () => reply({ ...item(9), state: "OPEN", body: "Body" });
    };
    open("old");
    await say("old", f => f.reading === true && typeof f.url === "string");
    await until(() => fake.calls.length === 4, 1000);
    request({ type: "prs.close", id: "old" });
    release();
    await Bun.sleep(20);
    expect(frames.filter(f => f.id === "old")).toHaveLength(1);
    open("held");
    await until(() => fake.calls.length === 5, 1000);
    release();
    await say("held", f => f.body === "Body" && !f.reading);
    request({ type: "prs.close", id: "held" });
    open("cached");
    await say("cached", f => f.body === "Body" && !f.reading);
    expect(fake.calls).toHaveLength(5);
    remote = (_req, reply) => reply([], { truncated: true });
    advance(120_000);
    await until(() => board("peer")?.stale, 1000);
    expect(board("peer")?.cards).toHaveLength(8);
    remote = (_req, reply) => reply([], { code: 4 });
    advance(120_000);
    await until(() => board("peer")?.notice === "gh_signed_out", 1000);
    watch([peer], true);
    const pausedCount = fake.calls.length;
    advance(240_000);
    open("paused");
    expect(fake.calls).toHaveLength(pausedCount);
    remote = (req, reply) => {
      const args = params(req)!.argv!;
      if (args[2] === "list") reply(Array.from({ length: 8 }, (_, i) => item(i + 1)));
      else {
        expect(args.slice(0, 5)).toEqual(["gh", "pr", "view", "9", "--json"]);
        expect(args[5]).not.toContain("body");
        reply({ state: "MERGED" });
      }
    };
    watch([peer]);
    const top = () => (board("peer")?.cards as { state: string; number: number }[])[0];
    await until(() => top()?.state === "merged", 1000);
    expect(top()?.number).toBe(9);
    advance(179_999);
    expect(top()?.state).toBe("merged");
    advance(1);
    await until(() => top()?.number === 8, 1000);
    remote = (_req, reply) => reply([]);
    roster.updateDocument("peer", doc("/changed/checkout"));
    sync();
    await until(() => params(fake.calls.at(-1))?.cwd === "/changed/checkout" &&
      (board("peer")?.cards as unknown[] | undefined)?.length === 0, 1000);
    expect(frames.filter(f => f.id === "cached")).toHaveLength(1);
    watch([local]);
    open("old-room");
    expect(frames.some(f => ["paused", "wrong-page", "old-room"].includes(String(f.id)))).toBe(false);
  } finally { owner.abort(); timers.clear(); await fake.close(); }
});
