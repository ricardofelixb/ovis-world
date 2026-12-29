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

function fakeClock() {
  let time = 0;
  const timers = new Map<() => void, number>();
  return {
    now: () => time,
    wait(ms: number, run: () => void) { timers.set(run, time + ms); return () => { timers.delete(run); }; },
    advance(ms: number) {
      time += ms;
      const due = [...timers].filter(([, at]) => at <= time);
      for (const [run] of due) if (timers.delete(run)) run();
    },
  };
}

function execResult(value: unknown, flags = {}) {
  return { code: 0, stdout: Buffer.from(JSON.stringify(value)).toString("base64"), stderr: "", timed_out: false, truncated: false, ...flags };
}

test("watches only visible hc checkouts, pages locally and validates held and missing cards", async () => {
  const frames: Parameters<Send>[0][] = [];
  const owner = new AbortController();
  const clock = fakeClock(), { advance } = clock;
  let remote: (req: Request, reply: (value: unknown, flags?: object) => void) => void = (_req, reply) => reply(Array.from({ length: 9 }, (_, i) => item(i + 1)));
  const fake = await fakeHc({ onCall(req, peer) {
    if (req.method !== "machine.exec") return;
    const reply = (value: unknown, flags = {}) => peer.write(rpc(req.id, execResult(value, flags)));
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
    const local = { machine_id: "local", workspace_id: "space:room" }, peer = { ...local, machine_id: "hc:peer" };
    const watch = (rooms = [local, peer], paused = false) => request({ type: "prs.watch", rooms, paused });
    const board = (machine: string) => frames.findLast(f => f.type === "prs.board" && f.machine_id === machine);
    const say = (id: string, test: (f: Parameters<Send>[0]) => boolean) => until(() => frames.some(f => f.type === "prs.detail" && f.id === id && test(f)), 1000);
    watch([local, peer, { ...peer, workspace_id: "guessed" }]);
    await until(() => board(peer.machine_id) && board("local"), 1000);
    expect(fake.calls.slice(1).map(r => [params(r)?.on, params(r)?.cwd])).toEqual([[undefined, "/local/checkout"], ["peer", "/remote/checkout"]]);
    const cards = (machine: string) => board(machine)?.cards as { id: string; number: number; full: boolean; title: string }[];
    expect(board(peer.machine_id)).toMatchObject({ page: 0, pages: 2, more: 1 });
    expect(cards(peer.machine_id).map(({ number, full }) => [number, full])).toEqual(Array.from({ length: 8 }, (_, i) => [9 - i, true]));
    expect(cards("local").map(({ title }) => title)).toEqual(["Local"]);
    const card = cards(peer.machine_id)[0]!.id;
    watch([{ ...peer, page: 1 } as typeof peer]);
    expect(board(peer.machine_id)?.page).toBe(1);
    expect(cards(peer.machine_id).map(({ number }) => number)).toEqual([1]);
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
    request({ type: "prs.close", id: "cached" });
    remote = (_req, reply) => reply([], { truncated: true });
    advance(120_000);
    await until(() => board(peer.machine_id)?.stale, 1000);
    expect(board(peer.machine_id)?.cards).toHaveLength(8);
    remote = (_req, reply) => reply([], { code: 4 });
    advance(120_000);
    await until(() => board(peer.machine_id)?.notice === "gh_signed_out", 1000);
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
    const top = () => (board(peer.machine_id)?.cards as { state: string; number: number }[])[0];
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
      (board(peer.machine_id)?.cards as unknown[] | undefined)?.length === 0, 1000);
    expect(frames.filter(f => f.id === "cached")).toHaveLength(1);
    watch([local]);
    open("old-room");
    expect(frames.some(f => ["paused", "wrong-page", "old-room"].includes(String(f.id)))).toBe(false);
  } finally { owner.abort(); await fake.close(); }
});

const numbers = (n: number) => Array.from({ length: n }, (_, i) => item(i + 1));
async function boardFixture(initial: unknown[]) {
  const clock = fakeClock(), owner = new AbortController();
  const frames: Parameters<Send>[0][] = [];
  const views: ((value: unknown) => void)[] = [];
  let list = initial, lists = 0;
  const fake = await fakeHc({ onCall(req, peer) {
    if (req.method !== "machine.exec") return;
    const reply = (value: unknown) => peer.write(rpc(req.id, execResult(value)));
    if (params(req)?.argv?.[2] === "list") { lists++; reply(list); }
    else views.push(reply);
    return true;
  } });
  const close = async () => { owner.abort(); await fake.close(); };
  try {
    const client = await connectHc({ kind: "socket", path: fake.path }, owner.signal);
    const roster = new HcRoster("local", "Local", () => {});
    roster.start({ seq: 0, terminals: [{ address: "a", argv: ["pi"], cwd: "/checkout", state: "live", created_ms: 1, pid: 1,
      labels: { "herdr.space": "room" } }] }, []);
    const scope = { client, roster };
    const { request } = hcPulls(() => scope, frame => frames.push(frame), owner.signal, clock);
    const room = { machine_id: "local", workspace_id: "space:room" };
    const watch = (page = 0, paused = false) => request({ type: "prs.watch", rooms: [{ ...room, page }], paused });
    const board = () => frames.findLast(f => f.type === "prs.board");
    const cards = () => (board()?.cards ?? []) as { id: string; number: number; state: string }[];
    watch();
    await until(board, 1000);
    return { watch, board, cards, views, close, request, setList: (value: unknown[]) => { list = value; }, lists: () => lists,
      advance: clock.advance, flush: () => client.call("machine.list", {}, owner.signal),
      open: (id: string, card_id = cards()[0]!.id) => request({ type: "prs.open", ...room, id, card_id, full: true }),
      detail: (id: string) => frames.findLast(f => f.type === "prs.detail" && f.id === id),
    };
  } catch (error) { await close(); throw error; }
}

test("resumes a held read after pausing without requiring another open", async () => {
  const f = await boardFixture([item(1)]);
  try {
    f.open("held");
    await until(() => f.views.length === 1, 1000);
    expect(f.detail("held")).toMatchObject({ reading: true });
    f.watch(0, true);
    f.views[0]!({ ...item(1), state: "OPEN", body: "Abandoned reply" });
    await f.flush();
    expect(f.views).toHaveLength(1);
    expect(f.detail("held")).not.toHaveProperty("body");
    f.watch();
    await until(() => f.views.length === 2, 1000);
    f.views[1]!({ ...item(1), state: "OPEN", body: "Resumed reply" });
    await until(() => f.detail("held")?.body === "Resumed reply", 1000);
    expect(f.detail("held")).not.toHaveProperty("reading");
  } finally { await f.close(); }
});

test("fresh list facts replace cached review and checks for held and reopened cards", async () => {
  const passing = { __typename: "CheckRun", status: "COMPLETED", conclusion: "SUCCESS", name: "build" };
  const pull = { ...item(1), reviewDecision: "APPROVED", statusCheckRollup: [passing] };
  const f = await boardFixture([pull]);
  try {
    f.open("held");
    await until(() => f.views.length === 1, 1000);
    f.views[0]!({ ...pull, state: "OPEN", body: "Description" });
    await until(() => f.detail("held")?.body, 1000);
    expect(f.detail("held")).toMatchObject({ review: "approved", checks: { passed: 1, failed: 0 } });
    f.setList([{ ...pull, reviewDecision: "CHANGES_REQUESTED", statusCheckRollup: [{ ...passing, conclusion: "FAILURE" }] }]);
    f.advance(120_000);
    await until(() => f.cards()[0]?.state === "blocked", 1000);
    const refreshed = { body: "Description", review: "changes_requested", checks: { passed: 0, failed: 1 } };
    expect(f.detail("held")).toMatchObject(refreshed);
    f.request({ type: "prs.close", id: "held" });
    f.open("reopened");
    expect(f.detail("reopened")).toMatchObject(refreshed);
    expect(f.views).toHaveLength(1);
    f.setList([item(1)]);
    f.advance(180_000);
    await until(() => f.cards()[0]?.state === "ready" && f.views.length === 2, 1000);
    f.views[1]!({ ...pull, state: "OPEN", body: "Updated description" });
    await until(() => f.detail("reopened")?.body === "Updated description", 1000);
    expect(f.detail("reopened")).toMatchObject({ checks: { passed: 0, failed: 0 } });
    expect(f.detail("reopened")?.review).toBeUndefined();
  } finally { await f.close(); }
});

test("retains an unexpired merge stamp through a refresh on another page", async () => {
  const f = await boardFixture(numbers(9));
  try {
    f.setList(numbers(8));
    f.advance(120_000);
    await until(() => f.views.length === 1, 1000);
    f.views[0]!({ state: "MERGED" });
    await until(() => f.cards()[0]?.state === "merged", 1000);
    f.watch(1);
    expect(f.cards().map(card => card.number)).toEqual([1]);
    f.advance(125_000);
    await until(() => f.lists() === 3, 1000);
    await f.flush();
    f.watch();
    expect(f.cards()[0]).toMatchObject({ number: 9, state: "merged" });
    f.advance(55_000);
    expect(f.cards()[0]).toMatchObject({ number: 8, state: "ready" });
  } finally { await f.close(); }
});

test("pages exactly 500 open pulls and rejects an oversized refresh", async () => {
  const f = await boardFixture(numbers(500));
  try {
    expect(f.board()).toMatchObject({ page: 0, pages: 63, more: 492 });
    expect(f.cards().map(card => card.number)).toEqual([500, 499, 498, 497, 496, 495, 494, 493]);
    f.watch(64);
    expect(f.board()).toMatchObject({ page: 62, pages: 63, more: 0 });
    expect(f.cards().map(card => card.number)).toEqual([4, 3, 2, 1]);
    expect(f.lists()).toBe(1);
    f.setList(numbers(501));
    f.advance(120_000);
    await until(() => f.board()?.stale, 1000);
    expect(f.cards().map(card => card.number)).toEqual([4, 3, 2, 1]);
  } finally { await f.close(); }
});
