import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { emptyWorld, type AgentRecord } from "../../src/model";
import { plainBody } from "../../src/ovis/pull-details";
import { pullBoards } from "../../src/ovis/pulls";
import { startFakeOvis } from "../fake-ovis";
import { testProfile } from "../profile";

const SECOND = 1000;
const MINUTE = 60 * SECOND;
const OPEN = { merge_state: "blocked", mergeable: false };
const CLEAN = { merge_state: "clean", mergeable: true };
type Card = { id: string; number: number; title: string; state: string; reason?: string; review_requested?: true; full?: true; stale?: true };
type Thread = { path: string; line?: number; author?: string; body: string; comments?: number };
type Detail = { id: string; reading?: true; failed?: true; url?: string; author?: string; head?: string; base?: string; review?: string;
  checks?: { passed: number; failed: number; running: number; names: string[] }; threads?: number; review_threads?: Thread[];
  body?: string; additions?: number; deletions?: number; files?: number; opened_at?: number };
type Board = { machine_id: string; workspace_id: string; cards: Card[]; more: number; page?: number; pages?: number; stale?: true; notice?: string };

class Clock {
  time = 1_700_000_000_000;
  private timers = new Set<{ at: number; run: () => void }>();
  now = () => this.time;
  wait = (ms: number, run: () => void) => {
    const timer = { at: this.time + ms, run };
    this.timers.add(timer);
    return () => { this.timers.delete(timer); };
  };
  pending = () => this.timers.size;
  /** Runs the next timer due before `end`. False when there is none. */
  step(end: number) {
    const next = [...this.timers].filter(t => t.at <= end).sort((a, b) => a.at - b.at)[0];
    this.time = next ? Math.max(this.time, next.at) : end;
    if (next) { this.timers.delete(next); next.run(); }
    return !!next;
  }
}

const item = (number: number, fields: object = {}) => ({
  repo: "owner/garden", repo_name: "garden", host: "github", number, title: `Change ${number}`, url: "", head_ref: `b${number}`,
  base_ref: "main", state: "open", draft: false, author: null, checks_state: "pass", checks_label: "", review_decision: "APPROVED",
  workspace_id: null, pane_id: null, repo_workspace_id: "w", ...fields,
});
const agent = (paneId: string, workspaceId: string, machineId = "local") =>
  ({ key: paneId, paneId, workspaceId, machineId, freshness: "live" }) as AgentRecord;

/** GitHub as the fake host tells it. `items` and `views` can change between reads. */
async function office(run: (office: {
  host: { items: object[]; views: Record<number, object>; warning: object | null; broken: boolean; viewsBroken: boolean; hold?: Promise<void>;
    holdViews?: Promise<void>; github?: (route: string, query: URLSearchParams) => Response | Promise<Response> };
  watch(rooms: ([string, string] | [string, string, number])[], paused?: boolean, ahead?: string[]): Promise<void>;
  after(ms: number): Promise<void>;
  boards: Board[]; board(workspace?: string): Board | undefined; states(workspace?: string): Record<number, string>;
  open(number: number, id?: string, workspace?: string, machine?: string): Promise<Detail | undefined>; shut(id: string): Promise<void>;
  details: Detail[]; detail(): Detail | undefined; forked(): string[];
  overviews(): string[]; reads(): string[]; most(): number; clock: Clock; owner: AbortController;
}) => Promise<void>, timeout?: number) {
  const host: Parameters<typeof run>[0]["host"] = { items: [], views: {}, warning: null, broken: false, viewsBroken: false };
  let open = 0, most = 0, views = 0;
  async function answer(make: () => Response, single = false) {
    open++;
    if (single) most = Math.max(most, ++views);
    await Bun.sleep(2);
    await host.hold;
    if (single) await host.holdViews;
    open--;
    if (single) views--;
    return make();
  }
  const failed = (status = 502) => Response.json({ error: { code: "gh_failed", message: "private repo owner/garden" } }, { status });
  const fake = await startFakeOvis({ runtime: "hc", steps: [] }, {
    pullRequests: () => answer(() => host.broken ? failed()
      : Response.json({ items: host.items, repos_checked: 1, cli_warning: host.warning })),
    pullRequest: (_machine, request) => answer(() => {
      const number = Number(new URL(request.url).searchParams.get("pr_number"));
      return host.viewsBroken ? failed() : Response.json({ number, title: `Change ${number}`, state: "open", draft: false,
        checks: [], ...OPEN, ...host.views[number] });
    }, true),
    github: (route, request) => host.github?.(route, new URL(request.url).searchParams) ?? new Response(null, { status: 404 }),
  });
  const clock = new Clock();
  const owner = new AbortController();
  const boards: Board[] = [];
  const world = { ...emptyWorld(), agents: { a: agent("p", "w"), b: agent("p2", "w2"), c: agent("far", "w", "sky") } };
  const details: Detail[] = [];
  let inFlight = 0;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    const tracked = /\/workspace\/prs?(?:\?|$)/.test(url);
    if (tracked) inFlight++;
    try {
      return await fetch(input, init);
    } finally {
      if (tracked) inFlight--;
    }
  }, { preconnect: fetch.preconnect });
  const request = pullBoards({ url: fake.url, fetchImpl }, frame => {
    expect(["prs.board", "prs.detail"]).toContain(frame.type);
    if (frame.type === "prs.detail") details.push(frame as unknown as Detail);
    else boards.push(frame as unknown as Board);
  }, owner.signal, () => world, clock, timeout);
  async function settle() {
    const seen = () => fake.log.requests.length + boards.length + details.length;
    const busy = () => Boolean((open || inFlight) && !host.hold && !host.holdViews);
    for (let quiet = 0; quiet < 2;) {
      const before = seen();
      await Bun.sleep(15);
      quiet = !busy() && before === seen() ? quiet + 1 : 0;
    }
  }
  const board = (workspace = "w") => boards.findLast(b => b.workspace_id === workspace);
  const matching = (route: RegExp) => fake.log.requests.filter(request => route.test(request));
  try {
    await run({
      host, boards, board, clock, owner, details, detail: () => details.at(-1), forked: () => matching(/fork\/github/),
      async open(number, id = `open-${number}`, workspace = "w", machine_id = "local") {
        const card = boards.findLast(b => b.machine_id === machine_id && b.workspace_id === workspace)?.cards.find(c => c.number === number);
        request({ type: "prs.open", id, machine_id, workspace_id: workspace, card_id: card?.id ?? "0".repeat(16), ...(card?.full && { full: true }) });
        await settle();
        return details.findLast(d => d.id === id);
      },
      async shut(id) {
        request({ type: "prs.close", id });
        await settle();
      },
      most: () => most,
      states: workspace => Object.fromEntries((board(workspace)?.cards ?? []).map(c => [c.number, c.state])),
      overviews: () => matching(/workspace\/prs/), reads: () => matching(/workspace\/pr\?/),
      async watch(rooms, paused = false, ahead) {
        request({ type: "prs.watch", rooms: rooms.map(([machine_id, workspace_id, page]) => ({ machine_id, workspace_id, ...(page !== undefined && { page }) })), paused, ...(ahead && { ahead }) });
        await settle();
      },
      async after(ms) {
        const end = clock.time + ms;
        while (clock.step(end)) await settle();
        await settle();
      },
    });
  } finally {
    owner.abort();
    await fake.close();
  }
}

test("a room shows the open pull requests of its workspace by branch, link or repository", async () => {
  await office(async ({ host, watch, board, states }) => {
    host.items = [
      item(1, { workspace_id: "w", repo_workspace_id: "other" }), item(2, { workspace_id: "other", linked_workspace_ids: ["x", "w"], repo_workspace_id: null }),
      item(3), item(4, { workspace_id: "other", repo_workspace_id: "other" }), item(5, { workspace_id: "w2" }),
      item(6, { state: "merged" }), item(7, { state: "closed" }), item(8, { state: undefined }), item(9, { host: "gitlab" }),
    ];
    await watch([["local", "w"], ["local", "w2"]]);
    expect(Object.keys(states()).map(Number).sort()).toEqual([1, 2, 3, 5, 8]);
    expect(Object.keys(states("w2"))).toEqual(["5"]);
    expect(board("w2")).toMatchObject({ machine_id: "local", more: 0 });
  });
});

test("lamps: only a readable, mergeable pull request is ready, and conflicts are blocked", async () => {
  await office(async ({ host, watch, states, reads }) => {
    host.items = [
      item(1), item(2, { checks_state: "none", review_decision: null }), item(3, { checks_state: "fail" }), item(4, { review_decision: "CHANGES_REQUESTED" }),
      item(5), item(6, { checks_state: "pending" }), item(7, { draft: true, checks_state: "fail" }), item(8, { review_decision: "REVIEW_REQUIRED" }),
    ];
    host.views = { 1: CLEAN, 2: CLEAN, 5: { merge_state: "dirty" }, 6: { merge_state: "blocked" }, 8: { merge_state: "unknown" } };
    await watch([["local", "w"]]);
    expect(states()).toEqual({ 1: "ready", 2: "ready", 3: "blocked", 4: "blocked", 5: "blocked", 6: "waiting", 7: "draft", 8: "waiting" });
    // Drafts and cards the overview already makes red need no read of their own.
    expect(reads().map(r => Number(/pr_number=(\d+)/.exec(r)![1])).sort()).toEqual([1, 2, 5, 6, 8]);
    expect(reads()[0]).toMatch(/pane_id=p&pr_number=\d+&pr_repo=owner%2Fgarden/);
    expect(reads().join()).not.toContain("directory");
  });
});

test("a mergeable pull request is still red or amber when either read has failed or pending checks", async () => {
  await office(async ({ host, watch, after, states }) => {
    const unstable = (...checks: string[]) => ({ merge_state: "unstable", mergeable: true, checks: checks.map(state => ({ state })) });
    host.items = [item(1, { checks_state: "pending" }), item(2), item(3), item(4), item(5)];
    host.views = { 1: unstable("pass"), 2: unstable("pending", "pass"), 3: unstable("fail", "pending"), 4: unstable("neutral", "skipped", "pass"), 5: unstable("pass") };
    await watch([["local", "w"]]);
    expect(states()).toEqual({ 1: "waiting", 2: "waiting", 3: "blocked", 4: "ready", 5: "ready" });
    // One that is no longer listed has only its own read. A rerun turns a red lamp amber.
    host.items = [item(1), item(2), item(3, { checks_state: "pending" }), item(4)];
    host.views[5] = unstable("pending");
    host.views[3] = unstable("pending");
    await after(2 * MINUTE);
    expect(states()).toEqual({ 1: "ready", 2: "waiting", 3: "waiting", 4: "ready", 5: "waiting" });
  });
});

test("a lamp is never green before its own read, or after the checks change", async () => {
  await office(async ({ host, watch, after, states, boards, reads }) => {
    host.items = [item(1)];
    host.views = { 1: CLEAN };
    await watch([["local", "w"]]);
    expect(boards.map(b => b.cards[0]?.state)).toEqual(["waiting", "ready"]);
    host.items = [item(1, { checks_state: "pending" })];
    host.viewsBroken = true;
    await after(2 * MINUTE);
    expect(states()).toEqual({ 1: "waiting" });
    expect(reads()).toHaveLength(2);
  });
});

test("ready first, then blocked, waiting and drafts, newest first, with the rest counted", async () => {
  await office(async ({ host, watch, board }) => {
    host.items = Array.from({ length: 13 }, (_, i) => item(i + 1, { draft: i < 2, checks_state: i === 4 || i === 11 ? "fail" : "pass" }));
    host.views = { 3: CLEAN, 9: CLEAN };
    await watch([["local", "w"]]);
    expect(board()!.cards.map(c => c.number)).toEqual([9, 3, 12, 5, 13, 11, 10, 8]);
    expect(board()!.more).toBe(5);
  });
});

test("cards hold their order until a round of reads is finished", async () => {
  await office(async ({ host, watch, boards }) => {
    host.items = [1, 2, 3, 4, 5, 6].map(n => item(n));
    host.views = { 1: CLEAN, 3: CLEAN };
    await watch([["local", "w"]]);
    const orders = boards.map(b => b.cards.map(c => c.number).join());
    expect([...new Set(orders)]).toEqual(["6,5,4,3,2,1", "3,1,6,5,4,2"]);
  });
});

test("a merge is confirmed before its stamp, which leaves after three minutes", async () => {
  await office(async ({ host, watch, after, states, reads }) => {
    host.items = [item(1), item(2), item(3)];
    host.views = { 1: CLEAN };
    await watch([["local", "w"]]);
    const before = reads().length;
    host.items = [item(3)];
    host.views = { 1: { state: "merged" }, 2: { state: "closed" } };
    await after(2 * MINUTE);
    expect(reads().length).toBe(before + 2);
    expect(states()).toEqual({ 1: "merged", 3: "waiting" });
    await after(3 * MINUTE - SECOND);
    expect(states()).toMatchObject({ 1: "merged" });
    await after(2 * SECOND);
    expect(states()).toEqual({ 3: "waiting" });
  });
});

test("on a full board a merged card keeps its slot for its stamp, then the next one takes it", async () => {
  await office(async ({ host, watch, after, boards, board }) => {
    const numbers = () => board()!.cards.map(c => c.number);
    host.items = [1, 2, 3, 4, 5, 6, 7, 8, 9].map(n => item(n));
    host.views = Object.fromEntries([1, 2, 3, 4, 5, 6, 7, 8, 9].map(n => [n, CLEAN]));
    await watch([["local", "w"]]);
    expect(numbers()).toEqual([9, 8, 7, 6, 5, 4, 3, 2]);
    boards.length = 0;
    host.items = host.items.filter((_, i) => i !== 7);
    host.views[8] = { state: "merged" };
    await after(2 * MINUTE);
    expect(boards.every(b => b.cards[1]!.number === 8)).toBeTrue();
    expect(board()).toMatchObject({ cards: { 1: { number: 8, state: "merged" } }, more: 1 });
    await after(3 * MINUTE - SECOND);
    expect(numbers()).toEqual([9, 8, 7, 6, 5, 4, 3, 2]);
    await after(2 * SECOND);
    expect(numbers()).toEqual([9, 7, 6, 5, 4, 3, 2, 1]);
    expect(board()!.more).toBe(0);
  });
});

test("a new card can't push one off the board before its merge is confirmed, and an unseen merge gets no card", async () => {
  await office(async ({ host, watch, after, board }) => {
    host.items = [1, 2, 3, 4, 5, 6, 7, 8, 9].map(n => item(n));
    await watch([["local", "w"]]);
    host.items = [3, 4, 5, 6, 7, 8, 9].map(n => item(n)).concat(item(10, { checks_state: "fail" }), item(11, { checks_state: "fail" }));
    host.views = { 1: { state: "merged" }, 2: { state: "merged" } };
    await after(2 * MINUTE);
    expect(board()!.cards.map(c => c.number)).toEqual([11, 10, 9, 8, 7, 6, 5, 2]);
    expect(board()!.cards[7]!.state).toBe("merged");
    await after(3 * MINUTE + SECOND);
    expect(board()!.cards.map(c => c.number)).toEqual([11, 10, 9, 8, 7, 6, 5, 4]);
    expect(board()!.more).toBe(1);
  });
});

test("a missing pull request that is still open or cannot be read stays", async () => {
  await office(async ({ host, watch, after, board, states }) => {
    host.items = [item(1), item(2)];
    await watch([["local", "w"]]);
    host.items = [];
    host.viewsBroken = true;
    await after(2 * MINUTE);
    expect(board()!.cards.map(c => [c.number, c.stale])).toEqual([[2, true], [1, true]]);
    host.viewsBroken = false;
    host.views = { 1: { state: "merged" } };
    await after(6 * MINUTE);
    expect(states()).toEqual({ 1: "merged", 2: "waiting" });
    expect(board()!.cards.some(c => c.stale)).toBeFalse();
  });
});

test("a failed overview keeps the last cards and says so, never an empty board", async () => {
  await office(async ({ host, watch, after, board, reads }) => {
    host.broken = true;
    await watch([["local", "w"]]);
    expect(board()).toMatchObject({ cards: [], more: 0, stale: true });
    host.broken = false;
    host.items = [item(1, { checks_state: "fail" })];
    await after(2 * MINUTE);
    expect(board()!.cards).toHaveLength(1);
    expect(board()!.stale).toBeUndefined();
    host.broken = true;
    await after(2 * MINUTE);
    expect(board()).toMatchObject({ cards: [{ number: 1 }], stale: true });
    expect(reads()).toEqual([]);
  });
});

test("a missing or signed-out GitHub CLI gives a notice and confirms nothing", async () => {
  for (const [code, notice] of [["gh_missing", "gh_missing"], ["gh_signed_out", "gh_signed_out"], ["git_unavailable", undefined]] as const) {
    await office(async ({ host, watch, after, board, reads }) => {
      host.items = [item(1)];
      await watch([["local", "w"]]);
      const before = reads().length;
      host.items = [];
      host.warning = { code, message: "private words" };
      await after(2 * MINUTE);
      expect(board()).toMatchObject({ cards: [{ number: 1 }], stale: true });
      expect(board()!.notice).toBe(notice);
      expect(reads()).toHaveLength(before);
      expect(JSON.stringify(board())).not.toContain("private");
    });
  }
});

test("a remote PC is read through its own route and panes", async () => {
  await office(async ({ host, watch, board, overviews, reads }) => {
    host.items = [item(1)];
    await watch([["sky", "w"]]);
    expect(board()).toMatchObject({ machine_id: "sky", cards: [{ number: 1 }] });
    expect(overviews()).toEqual(["GET /api/machines/sky/workspace/prs"]);
    expect(reads()).toEqual(["GET /api/machines/sky/workspace/pr?pane_id=far&pr_number=1&pr_repo=owner%2Fgarden"]);
  });
});

test("an unchanged office reads the overview every two minutes and each card every five, four at a time", async () => {
  await office(async ({ host, watch, after, overviews, reads, most, boards }) => {
    host.items = [1, 2, 3, 4, 5].map(n => item(n));
    await watch([["local", "w"]]);
    const shown = boards.length;
    expect([overviews().length, reads().length, most()]).toEqual([1, 5, 4]);
    await after(2 * MINUTE - SECOND);
    expect(overviews()).toHaveLength(1);
    await after(3 * MINUTE - SECOND);
    expect([overviews().length, reads().length]).toEqual([3, 5]);
    await after(2 * SECOND);
    expect([overviews().length, reads().length, most()]).toEqual([3, 10, 4]);
    expect(overviews().join()).not.toContain("refresh");
    // Nothing changed, so the game hears nothing.
    expect(boards).toHaveLength(shown);
  });
});

test("the top of every room's board is read before the end of any", async () => {
  await office(async ({ host, watch, reads }) => {
    host.items = [1, 2, 3, 4, 5, 6].flatMap(n => [item(n), item(n + 10, { repo_workspace_id: "w2" })]);
    await watch([["local", "w"], ["local", "w2"]]);
    const order = reads().map(read => Number(/pr_number=(\d+)/.exec(read)![1]));
    expect(order.slice(0, 4).sort((a, b) => a - b)).toEqual([5, 6, 15, 16]);
    expect(order).toHaveLength(12);
  });
});

test("the PCs of other floors are read once ahead of a visit, after this floor", async () => {
  await office(async ({ host, watch, after, boards, states, overviews, reads }) => {
    host.items = [item(1)];
    await watch([["local", "w"]], true, ["sky"]);
    expect(overviews()).toEqual([]);
    await watch([["local", "w"]], false, ["sky", "../x"]);
    expect(overviews()).toEqual(["GET /api/workspace/prs", "GET /api/machines/sky/workspace/prs"]);
    expect(reads()).toHaveLength(1);
    expect(boards.every(b => b.machine_id === "local")).toBeTrue();
    await after(MINUTE);
    expect(overviews()).toHaveLength(2);
    boards.length = 0;
    const visit = watch([["sky", "w"]], false, ["local"]);
    // From memory, before anything is read again.
    expect(boards).toMatchObject([{ machine_id: "sky", cards: [{ number: 1, state: "waiting" }] }]);
    await visit;
    expect(states()).toEqual({ 1: "waiting" });
    expect(overviews()).toHaveLength(2);
    await after(MINUTE);
    expect(overviews()).toHaveLength(3);
  });
});

test("a failed read ahead is not repeated, and the visit starts afresh", async () => {
  await office(async ({ host, watch, after, boards, overviews }) => {
    host.items = [item(1)];
    await watch([["local", "w"]]);
    host.broken = true;
    await watch([["local", "w"]], false, ["sky"]);
    await after(MINUTE);
    expect(overviews().filter(read => read.includes("sky"))).toHaveLength(1);
    host.broken = false;
    boards.length = 0;
    await watch([["sky", "w"]]);
    expect(overviews().filter(read => read.includes("sky"))).toHaveLength(2);
    expect(boards.some(b => b.stale)).toBeFalse();
    expect(boards.at(-1)!.cards).toHaveLength(1);
  });
});

test("arriving during a read ahead that then fails reads again at once", async () => {
  await office(async ({ host, watch, boards, overviews }) => {
    host.items = [item(1)];
    await watch([["local", "w"]]);
    const hold = Promise.withResolvers<void>();
    host.hold = hold.promise;
    await watch([["local", "w"]], false, ["sky"]);
    boards.length = 0;
    await watch([["sky", "w"]]);
    expect(boards).toEqual([]);
    host.broken = true;
    host.hold = undefined;
    hold.resolve();
    while (overviews().length < 3) await Bun.sleep(1);
    host.broken = false;
    await watch([["sky", "w"]]);
    expect(overviews().filter(read => read.includes("sky"))).toHaveLength(2);
    expect(boards.some(b => b.stale)).toBeFalse();
    expect(boards.at(-1)!.cards).toHaveLength(1);
  });
});

test("errors back off, for the overview and for each card", async () => {
  await office(async ({ host, watch, after, overviews }) => {
    host.broken = true;
    await watch([["local", "w"]]);
    await after(14 * MINUTE);
    expect(overviews()).toHaveLength(4); // 0, 2, 6 and 14 minutes
  });
  await office(async ({ host, watch, after, reads }) => {
    host.items = [item(1)];
    host.viewsBroken = true;
    await watch([["local", "w"]]);
    await after(16 * MINUTE);
    expect(reads()).toHaveLength(3); // 0, 5 and 15 minutes
  });
});

test("a pause stops every read, and a return reads at once only when the data is old", async () => {
  await office(async ({ host, watch, after, clock, overviews, reads, states }) => {
    host.items = [item(1)];
    await watch([["local", "w"]]);
    await watch([["local", "w"]], true);
    expect(clock.pending()).toBe(0);
    await after(MINUTE);
    await watch([["local", "w"]]);
    expect(overviews()).toHaveLength(1);
    await watch([["local", "w"]], true);
    // Merged on GitHub while the game was in the background.
    host.items = [];
    host.views = { 1: { state: "merged" } };
    await after(60 * MINUTE);
    expect([overviews().length, reads().length]).toEqual([1, 1]);
    await watch([["local", "w"]]);
    expect(overviews()).toHaveLength(2);
    expect(states()).toEqual({ 1: "merged" });
    await watch([]);
    await after(60 * MINUTE);
    expect(overviews()).toHaveLength(2);
  });
});

test("another floor gets only its own cards, and earlier merges stay away", async () => {
  await office(async ({ host, watch, after, boards, board, states, overviews }) => {
    host.items = [item(1), item(2), item(5, { repo_workspace_id: "w2" })];
    await watch([["local", "w"]]);
    boards.length = 0;
    await watch([["local", "w2"]]);
    expect(boards.every(b => b.workspace_id === "w2")).toBeTrue();
    expect(states("w2")).toEqual({ 5: "waiting" });
    expect(overviews()).toHaveLength(1);
    host.items = [item(2), item(5, { repo_workspace_id: "w2" })];
    host.views = { 1: { state: "merged" } };
    await after(30 * MINUTE);
    expect(board("w")).toBeUndefined();
    await watch([["local", "w"]]);
    expect(states()).toEqual({ 2: "waiting" });
    expect(boards.flatMap(b => b.cards).some(c => c.state === "merged")).toBeFalse();
  });
});

test("nothing is read or sent after the link ends, and a slow host is given up on", async () => {
  await office(async ({ host, watch, after, owner, boards, clock, overviews }) => {
    const gate = Promise.withResolvers<void>();
    host.hold = gate.promise;
    host.items = [item(1)];
    await watch([["local", "w"]]);
    owner.abort();
    gate.resolve();
    await after(10 * MINUTE);
    await watch([["local", "w"]]);
    expect([boards.length, overviews().length, clock.pending()]).toEqual([0, 1, 0]);
  });
  await office(async ({ host, watch, board }) => {
    const gate = Promise.withResolvers<void>();
    host.hold = gate.promise;
    await watch([["local", "w"]]);
    await Bun.sleep(80);
    expect(board()).toMatchObject({ cards: [], stale: true });
    gate.resolve();
  }, 40);
});

test("host text and ids are sanitized and bounded, and frames never name a repository", async () => {
  await office(async ({ host, watch, board, reads, overviews }) => {
    host.items = [
      item(1, { title: `\x1b[31mFix‮\n${"x".repeat(300)}`, checks_state: "fail" }), item(2, { title: "\n", checks_state: "fail" }),
      item(-1), item(1.5), item(3, { repo: "owner/../garden" }), item(4, { repo: 7 }), item(5, { title: 5, draft: "no" }), null,
      ...Array.from({ length: 900 }, (_, i) => item(1000 + i, { repo_workspace_id: "elsewhere" })),
    ] as object[];
    await watch([["local", "w"], ["local", "w"]]);
    const cards = board()!.cards;
    expect(cards.map(c => c.number).sort()).toEqual([1, 2, 5]);
    expect(cards.find(c => c.number === 1)!.title).toBe(`Fix ${"x".repeat(116)}`);
    expect(cards.find(c => c.number === 2)!.title).toBe("Untitled");
    expect(cards.every(c => /^[0-9a-f]{16}$/.test(c.id))).toBeTrue();
    expect(JSON.stringify(board())).not.toMatch(/owner|garden/);
    const asked = reads().length + overviews().length;
    for (const id of ["..", ".", "a/b", "", "x".repeat(200)]) await watch([[id, "w"]]);
    await watch([["local", ""]]);
    expect(reads().length + overviews().length).toBe(asked);
  });
});

// ---- one card picked up ----

const checks = (...states: string[]) => states.map((state, i) => ({ name: `${state} ${i}`, workflow: null, state, url: null, job_id: null }));
const VIEW = { head_ref: "vents", base_ref: "main", checks: checks("fail", "pending", "pass", "pass", "skipped"), threads: [{}, {}] };
const PAGE = { body: "## Why\n\nIt was **dry**.", additions: 120, deletions: 34, changed_files: 7, created_at: "2023-11-10T00:00:00Z" };
const URL_1 = "https://github.com/owner/garden/pull/1";
/** A fork host: the bare route answers 400 and `pulls` names the account for each repository. */
const fork = (page: object | (() => Response | Promise<Response>) = PAGE) => (route: string, query: URLSearchParams) =>
  route === "pulls" ? Response.json({ accounts: ["gardener"], review: [], yours: [{ repository: "Owner/Garden", number: 9, account: "gardener" }], team: [] })
    : !query.has("repo") ? Response.json({ error: { code: "bad_request" } }, { status: 400 })
      : typeof page === "function" ? page() : Response.json(page);

test("a card says why it is red or amber", async () => {
  await office(async ({ host, watch, board }) => {
    host.items = [
      item(1), item(2, { checks_state: "fail", review_decision: "CHANGES_REQUESTED" }), item(3, { review_decision: "CHANGES_REQUESTED" }), item(4),
      item(5, { checks_state: "pending", review_decision: "REVIEW_REQUIRED" }), item(6, { review_decision: "REVIEW_REQUIRED" }), item(7), item(8, { draft: true }),
    ];
    host.views = { 1: CLEAN, 4: { merge_state: "dirty" } };
    await watch([["local", "w"]]);
    expect(Object.fromEntries(board()!.cards.map(c => [c.number, c.reason]))).toEqual({
      1: undefined, 2: "checks_failed", 3: "changes_requested", 4: "conflicts", 5: "checks", 6: "review", 7: undefined, 8: undefined });
  });
});

test("on official Ovis a picked-up card gets checks, threads, review, author and branches", async () => {
  await office(async ({ host, watch, open, details, reads, forked }) => {
    host.items = [item(1, { url: URL_1, author: "fern", checks_state: "fail", review_decision: "REVIEW_REQUIRED" })];
    host.views = { 1: VIEW };
    await watch([["local", "w"]]);
    expect(reads()).toEqual([]);
    expect(await open(1)).toEqual({ type: "prs.detail", id: "open-1", url: URL_1, author: "fern", head: "vents", base: "main", review: "required",
      checks: { passed: 2, failed: 1, running: 1, names: ["fail 0"] }, threads: 2 } as unknown as Detail);
    // What the board already knew came first, with the read still running.
    expect(details[0]).toMatchObject({ id: "open-1", url: URL_1, author: "fern", reading: true });
    expect(reads()).toHaveLength(1);
    await open(1, "again");
    expect(forked()).toEqual(["GET /api/fork/github/pull"]);
  });
});

test("a fresh read is reused, and an old or outdated one is not", async () => {
  await office(async ({ host, watch, open, shut, after, reads, details }) => {
    host.items = [item(1)];
    await watch([["local", "w"]]);
    expect(reads()).toHaveLength(1);
    await open(1);
    expect(details).toHaveLength(1);
    expect(details[0]!.reading).toBeUndefined();
    expect(reads()).toHaveLength(1);
    await shut("open-1");
    host.items = [item(1, { checks_state: "fail" })];
    await after(2 * MINUTE);
    expect(reads()).toHaveLength(1);
    await open(1);
    expect(reads()).toHaveLength(2);
  });
});

test("a fork host adds the description, size and age, only for this PC", async () => {
  await office(async ({ host, watch, open, forked, boards }) => {
    host.items = [item(1)];
    host.github = fork();
    await watch([["local", "w"], ["sky", "w"]]);
    // The board says so before the card is picked up, so the card needs no other shape later.
    const full = (machine: string) => boards.findLast(b => b.machine_id === machine)!.cards[0]!.full;
    expect([full("local"), full("sky")]).toEqual([true, undefined]);
    expect(forked()).toEqual(["GET /api/fork/github/pull", "GET /api/fork/github/pulls"]);
    expect(await open(1)).toMatchObject({ body: "Why\n\nIt was dry.", additions: 120, deletions: 34, files: 7, opened_at: Date.parse(PAGE.created_at) });
    expect(forked()).toEqual(["GET /api/fork/github/pull", "GET /api/fork/github/pulls",
      "GET /api/fork/github/pull?repo=owner%2Fgarden&number=1&account=gardener"]);
    const remote = await open(1, "far", "w", "sky");
    expect(remote!.body).toBeUndefined();
    expect(remote).toMatchObject({ threads: 0 });
    expect(forked()).toHaveLength(3);
  });
});

test("a card picked up before its description was on offer keeps to the official facts", async () => {
  await office(async ({ host, watch, open, after, board, detail, forked }) => {
    const gate = Promise.withResolvers<void>();
    host.items = [item(1)];
    host.github = async (route, query) => {
      await gate.promise;
      return fork()(route, query);
    };
    await watch([["local", "w"]]);
    expect(board()!.cards[0]!.full).toBeUndefined();
    expect(await open(1)).toMatchObject({ threads: 0 });
    gate.resolve();
    await after(SECOND);
    expect(board()!.cards[0]!.full).toBeTrue();
    expect(detail()).not.toHaveProperty("body");
    expect(forked()).toHaveLength(2);
    expect(await open(1, "again")).toMatchObject({ body: "Why\n\nIt was dry." });
  });
});

test("a repository no account lists reads like official Ovis", async () => {
  await office(async ({ host, watch, open, board }) => {
    host.items = [item(1, { repo: "other/shed" })];
    host.github = fork();
    await watch([["local", "w"]]);
    expect(board()!.cards[0]!.full).toBeUndefined();
    const card = await open(1);
    expect(card).toMatchObject({ threads: 0 });
    expect([card!.failed, card!.reading, card!.body]).toEqual([undefined, undefined, undefined]);
    // Listed since: the pick-up asked again, so the next one has it.
    host.github = (route, query) => route === "pulls" ? Response.json({ yours: [{ repository: "other/shed", account: "gardener" }] }) : fork()(route, query);
    await open(1, "asks");
    expect(board()!.cards[0]!.full).toBeTrue();
    expect(await open(1, "has-it")).toMatchObject({ additions: 120 });
  });
});

test("a failed read says so, keeps what is known and is tried again on the next pick-up", async () => {
  await office(async ({ host, watch, open, shut, reads }) => {
    host.items = [item(1, { url: URL_1, checks_state: "fail" })];
    host.viewsBroken = true;
    host.github = fork(() => new Response(null, { status: 502 }));
    await watch([["local", "w"]]);
    expect(await open(1)).toMatchObject({ failed: true, url: URL_1 });
    expect(JSON.stringify(await open(1, "b"))).not.toContain("private");
    await shut("b");
    host.viewsBroken = false;
    host.github = fork();
    const card = await open(1, "c");
    expect(card).toMatchObject({ threads: 0, additions: 120 });
    expect(card!.failed).toBeUndefined();
    expect(reads()).toHaveLength(3);
  });
});

test("a slow read is given up on", async () => {
  await office(async ({ host, watch, open, detail }) => {
    const gate = Promise.withResolvers<void>();
    host.items = [item(1, { url: URL_1, checks_state: "fail" })];
    await watch([["local", "w"]]);
    host.holdViews = gate.promise;
    expect(await open(1)).toMatchObject({ reading: true, url: URL_1 });
    await Bun.sleep(80);
    expect(detail()).toMatchObject({ failed: true, url: URL_1 });
    expect(detail()!.reading).toBeUndefined();
    gate.resolve();
  }, 60);
});

test("putting the card back ends its reads, and only the newest card is answered", async () => {
  await office(async ({ host, watch, open, shut, details, reads, states }) => {
    const gate = Promise.withResolvers<void>();
    host.items = [item(1, { checks_state: "fail" }), item(2, { checks_state: "fail" })];
    host.github = (route, query) => query.has("repo") ? new Promise(() => {}) : fork()(route, query);
    await watch([["local", "w"]]);
    host.holdViews = gate.promise;
    await open(1, "a");
    await shut("other"); // An old request can't close a newer card.
    expect(details.at(-1)).toMatchObject({ id: "a", reading: true });
    await open(2, "b");
    const sent = details.length;
    await shut("b");
    gate.resolve();
    host.holdViews = undefined;
    await Bun.sleep(40);
    expect(details).toHaveLength(sent);
    expect(reads()).toHaveLength(2);
    expect(states()).toEqual({ 1: "blocked", 2: "blocked" });
    // The abandoned read counts neither as done nor as failed.
    host.github = undefined;
    expect(await open(1, "c")).toMatchObject({ id: "c", threads: 0 });
  });
});

test("a card that is not on that room's board is never read", async () => {
  await office(async ({ host, watch, open, reads, forked, board }) => {
    host.items = [1, 2, 3, 4, 5, 6, 7, 8, 9].map(n => item(n, { checks_state: "fail" })).concat(item(20, { repo_workspace_id: "w2", checks_state: "fail" }));
    await watch([["local", "w"], ["local", "w2"]]);
    expect(board()!.cards.some(c => c.number === 1)).toBeFalse();
    const nothing = { type: "prs.detail", failed: true } as object;
    expect(await open(1, "overflow")).toEqual({ ...nothing, id: "overflow" } as Detail);
    expect(await open(20, "elsewhere")).toEqual({ ...nothing, id: "elsewhere" } as Detail);
    expect(await open(9, "vacant", "w3")).toEqual({ ...nothing, id: "vacant" } as Detail);
    expect(await open(9, "bad id")).toBeUndefined();
    expect(reads()).toEqual([]);
    expect(forked()).toHaveLength(1);
  });
});

test("a held card follows its pull request, and stops when its room leaves", async () => {
  await office(async ({ host, watch, open, after, detail, details, reads, states }) => {
    host.items = [item(1, { checks_state: "pending" })];
    await watch([["local", "w"]]);
    await open(1);
    host.items = [item(1)];
    host.views = { 1: { ...CLEAN, checks: checks("pass") } };
    await after(2 * MINUTE);
    expect(detail()).toMatchObject({ checks: { passed: 1, failed: 0, running: 0, names: [] } });
    host.items = [];
    host.views = { 1: { state: "merged", threads: [{}] } };
    await after(2 * MINUTE);
    expect(states()).toEqual({ 1: "merged" });
    expect(detail()).toMatchObject({ threads: 1 });
    const [sent, asked] = [details.length, reads().length];
    await watch([["local", "w2"]]);
    await after(20 * MINUTE);
    expect([details.length, reads().length]).toEqual([sent, asked]);
  });
});

test("card text is cleaned and bounded, and only a github.com page can be opened", async () => {
  await office(async ({ host, watch, open }) => {
    const urls = ["http://github.com/o/r/pull/1", "https://github.com.evil.test/o/r/pull/1", "https://evil@github.com/o/r/pull/1", "https://github.com:8443/o/r/pull/1",
      "javascript:alert(1)", 5, `https://github.com/${"x".repeat(2100)}`];
    host.items = urls.map((url, i) => item(i + 1, { url, author: "fe\u202ern\n", checks_state: "fail" }));
    host.views = Object.fromEntries(urls.map((url, i) => [i + 1, { url, head_ref: "x".repeat(500), checks: Array(30).fill({ name: "x\n".repeat(200), state: "fail" }) }]));
    host.github = fork({ body: 7, additions: -1, deletions: "2", changed_files: 1.5, created_at: "soon" });
    await watch([["local", "w"]]);
    for (const i of urls.keys()) {
      const card = await open(i + 1);
      expect(card!.url, String(urls[i])).toBeUndefined();
      expect(card!.author).toBe("fern");
      expect(card!.head).toHaveLength(120);
      expect(card!.checks!.names).toHaveLength(4);
      expect(card!.checks!.names[0]!.length).toBeLessThanOrEqual(60);
      expect(card).toMatchObject({ body: "" });
      for (const key of ["additions", "deletions", "files", "opened_at"]) expect(card).not.toHaveProperty(key);
    }
  });
});

test("a description becomes plain text with its paragraphs and lists", () => {
  expect(plainBody(`<!-- template
hidden -->
## Why\r
\r
Some **bold** and _em_ with \`Map<string, number>\` and [a link](https://x.y/z).
A second line<br>and a third

- one
- two
  - nested
- [x] done
- [ ] later

3. third
4. fourth

![shot](https://img.test/a.png) <img src="x">
[![badge](https://img.test/b.svg)](https://ci.test)

<details><summary>More</summary>

inside

</details>

> quoted

| a | b |
|---|---|
| 1 | 2 |

\`\`\`ts
const a = 1;
\`\`\`
---
R&amp;D \u202e\x1b[31mred <!-- never closed`)).toBe(`Why

Some bold and em with Map<string, number> and a link.
A second line
and a third

• one
• two
  • nested
[x] done
[ ] later

3. third
4. fourth

More

inside

quoted

a b
1 2

const a = 1;

R&D red`);
  const long = plainBody("word ".repeat(5000));
  expect(long.length).toBeLessThanOrEqual(6000);
  expect(long.endsWith("…")).toBeTrue();
  expect(plainBody(null)).toBe("");
});

test("reviews requested from the fork host sort right after ready cards and carry a flag", async () => {
  await office(async ({ host, watch, board }) => {
    host.items = [
      item(1, { review_decision: "REVIEW_REQUIRED" }),
      item(2, { checks_state: "fail" }),
      item(3),
      item(4, { draft: true }),
      item(5, { review_decision: "REVIEW_REQUIRED" }),
    ];
    host.views = { 3: CLEAN };
    host.github = (route, query) => route === "pulls"
      ? Response.json({
        accounts: ["gardener"],
        review: [{ repository: "Owner/Garden", number: 1, account: "gardener" }, { repository: "Owner/Garden", number: 4, account: "gardener" }],
        yours: [], team: [],
      })
      : fork()(route, query);
    await watch([["local", "w"]]);
    expect(board()!.cards.map(c => c.number)).toEqual([3, 1, 2, 5, 4]);
    expect(board()!.cards.find(c => c.number === 1)!.review_requested).toBeTrue();
    expect(board()!.cards.find(c => c.number === 4)!.review_requested).toBeUndefined();
    expect(board()!.cards.find(c => c.number === 5)!.review_requested).toBeUndefined();
  });
});

test("paging shows pull requests past the first eight and allows picking them up", async () => {
  await office(async ({ host, watch, board, open }) => {
    host.items = Array.from({ length: 11 }, (_, i) => item(i + 1, { checks_state: "fail" }));
    host.views = { 1: VIEW, 2: VIEW, 3: VIEW };
    await watch([["local", "w"]]);
    expect(board()).toMatchObject({ page: 0, pages: 2, more: 3 });
    expect(board()!.cards.map(c => c.number)).toEqual([11, 10, 9, 8, 7, 6, 5, 4]);
    await watch([["local", "w", 1]]);
    expect(board()).toMatchObject({ page: 1, pages: 2, more: 0 });
    expect(board()!.cards.map(c => c.number)).toEqual([3, 2, 1]);
    expect(await open(2)).toMatchObject({ head: "vents", base: "main", threads: 2 });
    // Out-of-range pages clamp to the last page.
    await watch([["local", "w", 9]]);
    expect(board()).toMatchObject({ page: 1, pages: 2, more: 0 });
  });
});

test("unresolved review threads include sanitized file, line, author and comment excerpt", async () => {
  await office(async ({ host, watch, open }) => {
    host.items = [item(1, { checks_state: "fail" })];
    host.views = {
      1: {
        ...VIEW,
        threads: [
          { path: "src/pump.ts", line: 42, outdated: false, author: "sage\n", body: "**Close** the valve\n\nOn timeout.", comments: 3, url: null },
          { path: "README.md", line: null, outdated: true, author: null, body: "x".repeat(400), comments: 1, url: null },
        ],
      },
    };
    await watch([["local", "w"]]);
    const card = await open(1);
    expect(card!.threads).toBe(2);
    expect(card!.review_threads).toHaveLength(2);
    expect(card!.review_threads![0]).toEqual({ path: "src/pump.ts", line: 42, author: "sage", body: "Close the valve\n\nOn timeout.", comments: 3 });
    expect(card!.review_threads![1]!.path).toBe("README.md");
    expect(card!.review_threads![1]!.line).toBeUndefined();
    expect(card!.review_threads![1]!.comments).toBeUndefined();
    expect(card!.review_threads![1]!.body.length).toBeLessThanOrEqual(300);
    expect(card!.review_threads![1]!.body.endsWith("…")).toBeTrue();
  });
});

test("the companion serves the boards a game asks for over the link", async () => {
  const fake = await startFakeOvis({ runtime: "hc", steps: [] }, { requireToken: true,
    pullRequests: () => Response.json({ items: [item(7, { checks_state: "fail" })], repos_checked: 1, cli_warning: null }) });
  const dir = await mkdtemp(`${tmpdir()}/world-pulls-`);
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
    const picked = Promise.withResolvers<Record<string, unknown>>();
    ws.onopen = () => send("hello", { token, protocol: "ovis-world-ipc", major: 1, minor: 0, game_version: "test" });
    ws.onmessage = ({ data }) => {
      const frame = JSON.parse(data);
      if (frame.type === "welcome") send("prs.watch", { rooms: [{ machine_id: "local", workspace_id: "w" }], paused: false });
      if (frame.type === "prs.board") {
        reply.resolve(frame);
        send("prs.open", { id: "o", machine_id: "local", workspace_id: "w", card_id: frame.cards[0].id });
      }
      if (frame.type === "prs.detail") picked.resolve(frame);
    };
    expect(await reply.promise).toMatchObject({ v: 1, machine_id: "local", workspace_id: "w", more: 0,
      cards: [{ number: 7, title: "Change 7", state: "blocked", reason: "checks_failed" }] });
    expect(await picked.promise).toMatchObject({ v: 1, id: "o" });
    send("prs.close", { id: "o" });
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
