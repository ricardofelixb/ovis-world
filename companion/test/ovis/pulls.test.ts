import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { emptyWorld, type AgentRecord } from "../../src/model";
import { pullBoards } from "../../src/ovis/pulls";
import { startFakeOvis } from "../fake-ovis";

const SECOND = 1000;
const MINUTE = 60 * SECOND;
const OPEN = { merge_state: "blocked", mergeable: false };
const CLEAN = { merge_state: "clean", mergeable: true };
type Card = { id: string; number: number; title: string; state: string; stale?: true };
type Board = { machine_id: string; workspace_id: string; cards: Card[]; more: number; stale?: true; notice?: string };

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
  host: { items: object[]; views: Record<number, object>; warning: object | null; broken: boolean; viewsBroken: boolean; hold?: Promise<void> };
  watch(rooms: [string, string][], paused?: boolean): Promise<void>;
  after(ms: number): Promise<void>;
  boards: Board[]; board(workspace?: string): Board | undefined; states(workspace?: string): Record<number, string>;
  overviews(): string[]; reads(): string[]; most(): number; clock: Clock; owner: AbortController;
}) => Promise<void>, timeout?: number) {
  const host: Parameters<typeof run>[0]["host"] = { items: [], views: {}, warning: null, broken: false, viewsBroken: false };
  let open = 0, most = 0, views = 0;
  async function answer(make: () => Response, single = false) {
    open++;
    if (single) most = Math.max(most, ++views);
    await Bun.sleep(2);
    await host.hold;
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
  });
  const clock = new Clock();
  const owner = new AbortController();
  const boards: Board[] = [];
  const world = { ...emptyWorld(), agents: { a: agent("p", "w"), b: agent("p2", "w2"), c: agent("far", "w", "sky") } };
  const watch = pullBoards({ url: fake.url }, frame => {
    expect(frame.type).toBe("prs.board");
    boards.push(frame as unknown as Board);
  }, owner.signal, () => world, clock, timeout);
  async function settle() {
    for (let before = -1; before !== fake.log.requests.length + boards.length || (open && !host.hold);) {
      before = fake.log.requests.length + boards.length;
      await Bun.sleep(12);
    }
  }
  const board = (workspace = "w") => boards.findLast(b => b.workspace_id === workspace);
  const matching = (route: RegExp) => fake.log.requests.filter(request => route.test(request));
  try {
    await run({
      host, boards, board, clock, owner, most: () => most,
      states: workspace => Object.fromEntries((board(workspace)?.cards ?? []).map(c => [c.number, c.state])),
      overviews: () => matching(/workspace\/prs/), reads: () => matching(/workspace\/pr\?/),
      async watch(rooms, paused = false) {
        watch({ rooms: rooms.map(([machine_id, workspace_id]) => ({ machine_id, workspace_id })), paused });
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

test("an unchanged office reads the overview every two minutes and each card every five, two at a time", async () => {
  await office(async ({ host, watch, after, overviews, reads, most, boards }) => {
    host.items = [1, 2, 3, 4, 5].map(n => item(n));
    await watch([["local", "w"]]);
    const shown = boards.length;
    expect([overviews().length, reads().length, most()]).toEqual([1, 5, 2]);
    await after(2 * MINUTE - SECOND);
    expect(overviews()).toHaveLength(1);
    await after(3 * MINUTE - SECOND);
    expect([overviews().length, reads().length]).toEqual([3, 5]);
    await after(2 * SECOND);
    expect([overviews().length, reads().length, most()]).toEqual([3, 10, 2]);
    expect(overviews().join()).not.toContain("refresh");
    // Nothing changed, so the game hears nothing.
    expect(boards).toHaveLength(shown);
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

test("the companion serves the boards a game asks for over the link", async () => {
  const fake = await startFakeOvis({ runtime: "hc", steps: [] }, { requireToken: true,
    pullRequests: () => Response.json({ items: [item(7, { checks_state: "fail" })], repos_checked: 1, cli_warning: null }) });
  const dir = await mkdtemp(`${tmpdir()}/world-pulls-`);
  await Bun.write(`${dir}/ovis-world/config.json`, JSON.stringify({ url: fake.url, token_env: "OVIS_TOKEN", transcribe_via: "off" }));
  const child = Bun.spawn([process.execPath, `${import.meta.dir}/../../src/main.ts`], {
    env: { XDG_CONFIG_HOME: dir, OVIS_TOKEN: fake.token }, stdout: "pipe", stderr: "pipe",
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
      if (frame.type === "welcome") send("prs.watch", { rooms: [{ machine_id: "local", workspace_id: "w" }], paused: false });
      if (frame.type === "prs.board") reply.resolve(frame);
    };
    expect(await reply.promise).toMatchObject({ v: 1, machine_id: "local", workspace_id: "w", more: 0,
      cards: [{ number: 7, title: "Change 7", state: "blocked" }] });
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
