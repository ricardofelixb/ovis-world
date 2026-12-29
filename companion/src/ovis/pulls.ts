import { createHash } from "node:crypto";
import type { PullRequestOverviewItem, PullRequestsOverviewResponse, PullRequestView } from "@ovis/protocol/pull-request";
import { createHttpTransport, type HttpTransportOptions } from "@ovis/sdk/core";
import { createHostClient } from "@ovis/sdk/host";
import type { Send } from "../ipc/server";
import { sanitizeText, type WorldModel } from "../model";
import { pullPages } from "./extensions/github";
import { hireId } from "../ipc/hire";
import { githubUrl, pageDetails, viewDetails } from "./pull-details";

interface WatchRequest { type: "prs.watch"; rooms: { machine_id: string; workspace_id: string; page?: number }[]; paused: boolean; ahead?: string[] }
interface OpenRequest { type: "prs.open"; id: string; machine_id: string; workspace_id: string; card_id: string; full?: true }
export type PullsRequest = WatchRequest | OpenRequest | { type: "prs.close"; id: string };

// Every read runs `gh` on the room's PC.
const OVERVIEW_MS = 120_000;
const PULL_MS = 300_000;
const MAX_OVERVIEW_BACKOFF_MS = 900_000;
const MAX_PULL_BACKOFF_MS = 1_200_000;
const STAMP_MS = 180_000;
// Someone is looking at a picked-up card. Each `gh` run is given up on after 20 s.
const CARD_READ_MS = 25_000;
const MAX_READS = 4;
const MAX_ROOMS = 3;
const MAX_AHEAD = 16;
const MAX_ITEMS = 500;
const CARDS = 8;
const MAX_PAGE = 64;
// Reads go a little past the shown cards, or a ready one could hide behind the overflow.
const CANDIDATES = 20;
const MAX_TITLE_CHARS = 120;
const REPO = /^[\w-][\w.-]{0,99}\/[\w-][\w.-]{0,99}$/;
const NOTICES: Record<string, string> = { gh_missing: "gh_missing", gh_signed_out: "gh_signed_out" };
const REVIEWS: Record<string, string> = { APPROVED: "approved", CHANGES_REQUESTED: "changes_requested", REVIEW_REQUIRED: "required" };
const ORDER = ["ready", "blocked", "waiting", "draft"] as const;

interface Room { machine: string; workspace: string; page: number; since: number; order: string[]; sent: string }
interface Pull {
  id: string; repo: string; number: number; title: string; url?: string; author?: string;
  draft: boolean; checks: string; review: string | null;
  workspaces: (string | null)[];
  /** The branch's own workspace and a pane in it. */
  home: { workspace: string | null; pane: string | null };
  /** When the overview last listed it as open. */
  seen: number;
  missing: boolean;
  /** What its own read said, and the overview facts it was read for. */
  view?: { facts: string; at: number; checks: string; mergeable: boolean; conflicts: boolean; details: ReturnType<typeof viewDetails> };
  /** The fork's page, read only for a picked-up card. */
  page?: { facts: string; at: number; failed?: boolean; details?: ReturnType<typeof pageDetails> };
  next: number; failures: number; reading: boolean;
  ended?: { state: "merged" | "closed"; at: number };
}
interface Machine {
  id: string; pulls: Map<string, Pull>; asked: number; next: number;
  failures: number; reading: boolean; loaded: boolean; stale: boolean; notice?: string;
}

/** The card in the player's hand. */
interface Held { id: string; machine: string; workspace: string; pull: Pull; full: boolean; abort: AbortController; paging: boolean; sent: string }

const facts = (p: Pull) => `${p.draft}|${p.checks}|${p.review}`;
const failing = (p: Pull) => p.checks === "fail" || p.review === "CHANGES_REQUESTED";
const checksOf = (view: PullRequestView) => ["fail", "pending"].find(state => view.checks.some(c => c.state === state)) ?? "pass";
const machineId = (id: unknown): id is string => typeof id === "string" && /^[\w.-]{1,128}$/.test(id) && !/^\.+$/.test(id);
const backoff = (every: number, failures: number, most: number) => Math.min(most, every * 2 ** Math.max(0, failures - 1));

function status(p: Pull, now: number): { state: typeof ORDER[number]; reason?: string } {
  if (p.draft) return { state: "draft" };
  // Its own read counts until the overview tells something new.
  const view = p.view?.facts === facts(p) ? p.view : undefined;
  if (p.checks === "fail" || view?.checks === "fail") return { state: "blocked", reason: "checks_failed" };
  if (p.view?.conflicts) return { state: "blocked", reason: "conflicts" };
  if (failing(p)) return { state: "blocked", reason: "changes_requested" };
  // GitHub also calls it mergeable while optional checks run. Never ready on the overview's word or on an old read.
  if (view?.mergeable && view.checks === "pass" && p.checks !== "pending" && now - view.at < 2 * PULL_MS) return { state: "ready" };
  if (p.checks === "pending" || view?.checks === "pending") return { state: "waiting", reason: "checks" };
  return { state: "waiting", ...(p.review === "REVIEW_REQUIRED" && { reason: "review" }) };
}

function listed(item: PullRequestOverviewItem | null): item is PullRequestOverviewItem {
  return !!item && item.host !== "gitlab" && typeof item.repo === "string" && REPO.test(item.repo) &&
    Number.isSafeInteger(item.number) && item.number > 0;
}

const systemClock = {
  now: Date.now, // Wall time also counts while the PC sleeps.
  wait(ms: number, run: () => void) {
    const timer = setTimeout(run, ms);
    return () => clearTimeout(timer);
  },
};

/** Keeps the pull requests of the rooms in view current, and sends each room's board when it changes. */
export function pullBoards(config: HttpTransportOptions, send: Send, owner: AbortSignal, world: () => WorldModel,
  clock = systemClock, timeout = 45_000) {
  const transport = createHttpTransport(config);
  const reader = (signal: AbortSignal, ms: number) => createHostClient({
    fetch: (path, init) => transport.fetch(path, { ...init, signal: AbortSignal.any([signal, AbortSignal.timeout(ms)]) }),
  }).files;
  const files = reader(owner, timeout);
  const pages = pullPages(transport);
  let learned = false;
  let held: Held | undefined;
  const machines = new Map<string, Machine>();
  let rooms: Room[] = [];
  /** PCs of the other floors that haven't been read yet. Each gets one overview, so its boards are there on arrival. */
  let ahead: string[] = [];
  const tried = new Set<string>();
  let paused = true;
  let reads = 0;
  let cancel: (() => void) | undefined;
  owner.addEventListener("abort", () => cancel?.(), { once: true });

  function machineFor(id: string) {
    const pc: Machine = machines.get(id) ?? { id, pulls: new Map(), asked: -Infinity, next: 0, failures: 0, reading: false, loaded: false, stale: false };
    machines.set(id, pc);
    return pc;
  }

  const roomsOf = (pc: Machine, p: Pull) => rooms.filter(r => r.machine === pc.id && p.workspaces.includes(r.workspace));

  function visible(room: Room, p: Pull, now: number) {
    if (!p.workspaces.includes(room.workspace)) return false;
    // A stamp is for a merge the player was here for, not for one that was already done.
    return !p.ended || p.ended.state === "merged" && now < p.ended.at + STAMP_MS &&
      p.ended.at >= room.since && p.seen >= room.since - OVERVIEW_MS;
  }

  const reviewRequested = (machine: string, p: Pull) =>
    machine === "local" && !p.draft && !p.ended && pages.reviewRequested(p.repo, p.number);

  function pageOf(room: Room, count: number) {
    const pagesCount = Math.max(1, Math.ceil(count / CARDS));
    const page = Math.min(room.page, pagesCount - 1);
    return { page, pages: pagesCount, start: page * CARDS };
  }

  function sorted(pc: Machine, room: Room) {
    const now = clock.now();
    const rank = (p: Pull) => {
      const state = status(p, now).state;
      if (state === "ready") return 0;
      if (reviewRequested(room.machine, p)) return 1;
      return ORDER.indexOf(state) + 1;
    };
    return [...pc.pulls.values()].filter(p => visible(room, p, now))
      .sort((a, b) => rank(a) - rank(b) || b.number - a.number || (a.id < b.id ? -1 : 1));
  }

  // The overview can't show conflicts, and leaving it doesn't prove a merge.
  function candidates(pc: Machine, room: Room) {
    const all = sorted(pc, room);
    const { start } = pageOf(room, all.length);
    const picked = new Set<Pull>([...all.slice(0, CANDIDATES), ...all.slice(start, start + CANDIDATES)]);
    return [...picked].filter(p => !p.ended && (p.missing || !p.draft && !failing(p)));
  }

  /** The room's cards in order. One that merged, or left the list and isn't confirmed yet, keeps its slot. */
  function arranged(pc: Machine, room: Room) {
    const now = clock.now();
    const { start } = pageOf(room, room.order.length);
    const slots = room.order.slice(start, start + CARDS);
    const keeps = (p: Pull) => slots.includes(p.id) && (p.ended || p.missing && (p.reading || p.failures > 0 || p.next <= now));
    const pulls = sorted(pc, room).filter(p => !p.ended || slots.includes(p.id));
    const order = pulls.filter(p => !keeps(p));
    for (const [offset, id] of slots.entries()) {
      const kept = pulls.find(p => p.id === id && keeps(p));
      if (kept) order.splice(Math.min(start + offset, order.length), 0, kept);
    }
    return order;
  }

  const offers = (machine: string, p: Pull) => machine === "local" && pages.has(p.repo);

  /** Finds out which cards have more to tell, so their boards can say so before one is picked up. */
  const learn = (...signals: AbortSignal[]) =>
    void pages.learn(AbortSignal.any([owner, ...signals, AbortSignal.timeout(Math.min(timeout, CARD_READ_MS))])).then(update);

  function publish() {
    if (paused || owner.aborted) return;
    const now = clock.now();
    for (const room of rooms) {
      const pc = machines.get(room.machine)!;
      if (!pc.loaded) continue;
      const pulls = arranged(pc, room);
      const reading = candidates(pc, room).some(p => p.reading || p.next <= now);
      // Lamps change in place while a round of reads runs. Cards move once, after it.
      if (!reading || pulls.length !== room.order.length || pulls.some(p => !room.order.includes(p.id))) {
        room.order = pulls.map(p => p.id);
      }
      const { page, pages: pagesCount, start } = pageOf(room, room.order.length);
      const shown = room.order.slice(start, start + CARDS).map(id => pc.pulls.get(id)!);
      const after = room.order.slice(start + CARDS).map(id => pc.pulls.get(id)!).filter(p => !p.ended).length;
      const board = {
        type: "prs.board", machine_id: room.machine, workspace_id: room.workspace,
        cards: shown.map(p => ({
          id: p.id, number: p.number, title: p.title, ...(p.ended ? { state: "merged" } : status(p, now)),
          ...(reviewRequested(room.machine, p) && { review_requested: true }),
          ...(offers(room.machine, p) && { full: true }),
          ...(p.failures > 0 && (p.missing || p.view) && { stale: true }),
        })),
        more: after,
        ...(pagesCount > 1 && { page, pages: pagesCount }),
        ...(pc.stale && { stale: true }),
        ...(pc.notice && { notice: pc.notice }),
      };
      const frame = JSON.stringify(board);
      if (frame === room.sent) continue;
      room.sent = frame;
      send(board);
    }
  }

  function putBack() {
    held?.abort.abort();
    held = undefined;
  }

  /** The pull request behind a card, only while that card is on the room's board. */
  function onBoard(machine: string, workspace: string, id: string) {
    const room = rooms.find(r => r.machine === machine && r.workspace === workspace);
    if (!room) return undefined;
    const { start } = pageOf(room, room.order.length);
    return room.order.slice(start, start + CARDS).includes(id) ? machines.get(machine)?.pulls.get(id) : undefined;
  }

  /** Reads what the picked-up card still needs and sends what is known. */
  function describe() {
    if (!held || owner.aborted) return;
    const card = held;
    const { id, machine, workspace, pull: p, full } = card;
    if (onBoard(machine, workspace, p.id) !== p) return putBack();
    if (!paused) {
      const now = clock.now();
      if (now >= p.next && !p.reading) void readPull(machines.get(machine)!, p, card);
      const outdated = !p.page || p.page.facts !== facts(p) || now >= p.page.at + PULL_MS;
      if (full && outdated && !card.paging) void readPage(card);
    }
    const reading = p.reading || card.paging;
    const frame = {
      type: "prs.detail", id, ...(reading && { reading }), ...(!reading && (p.failures > 0 || full && p.page?.failed) && { failed: true }),
      author: p.author, review: REVIEWS[p.review ?? ""],
      ...p.view?.details, url: p.url ?? p.view?.details.url, ...(full && p.page?.details),
    };
    const sent = JSON.stringify(frame);
    if (sent === card.sent) return;
    card.sent = sent;
    send(JSON.parse(sent));
  }

  async function readPage(card: Held) {
    const { pull: p, abort } = card;
    const read = { facts: facts(p), at: clock.now() };
    card.paging = true;
    try {
      const page = await pages.page(p.repo, p.number, AbortSignal.any([owner, abort.signal, AbortSignal.timeout(Math.min(timeout, CARD_READ_MS))]));
      p.page = { ...read, details: pageDetails(page) };
    } catch {
      if (abort.signal.aborted) return;
      p.page = { ...p.page, ...read, failed: true };
    }
    card.paging = false;
    update();
  }

  function pickUp(msg: OpenRequest) {
    if (!hireId(msg.id)) return;
    putBack();
    const pull = onBoard(msg.machine_id, msg.workspace_id, msg.card_id);
    if (!pull) return send({ type: "prs.detail", id: msg.id, failed: true });
    // Try a failed read again, but not one that is still fresh.
    if (pull.failures && !pull.reading) pull.next = pull.failures = 0;
    if (pull.page?.failed) pull.page.at = 0;
    held = { id: msg.id, machine: msg.machine_id, workspace: msg.workspace_id, pull,
      full: msg.full === true && offers(msg.machine_id, pull), abort: new AbortController(), paging: false, sent: "" };
    // Listed since, or the last try failed. This card keeps its shape and the next pick-up has more.
    if (msg.machine_id === "local" && !offers("local", pull)) learn(held.abort.signal);
    update();
  }

  function apply(pc: Machine, items: PullRequestOverviewItem[], complete: boolean) {
    const now = clock.now();
    const present = new Set<string>();
    for (const item of items.slice(0, MAX_ITEMS)) {
      if (!listed(item)) continue;
      const id = createHash("sha256").update(`${item.repo.toLowerCase()}#${item.number}`).digest("hex").slice(0, 16);
      present.add(id);
      const known = pc.pulls.get(id);
      if (known?.ended) continue; // The host's cached overview can lag behind the pull request's own read.
      if (item.state === "merged" || item.state === "closed") {
        if (known) known.ended = { state: item.state, at: now };
        continue;
      }
      const before = known && facts(known);
      if (known?.missing) known.failures = 0;
      const pull: Pull = Object.assign(known ?? { id, next: 0, failures: 0, reading: false }, {
        repo: item.repo, number: item.number, title: sanitizeText(item.title, MAX_TITLE_CHARS) ?? "Untitled",
        url: githubUrl(item.url), author: sanitizeText(item.author, 60),
        draft: item.draft === true, checks: String(item.checks_state), review: item.review_decision,
        workspaces: [item.workspace_id, item.repo_workspace_id, ...(Array.isArray(item.linked_workspace_ids) ? item.linked_workspace_ids : [])],
        home: { workspace: item.workspace_id, pane: item.pane_id }, seen: now, missing: false,
      });
      if (facts(pull) !== before) pull.next = pull.failures = 0;
      pc.pulls.set(id, pull);
    }
    for (const [id, p] of pc.pulls) {
      if (present.has(id) || p.ended) continue;
      if (!roomsOf(pc, p).length) pc.pulls.delete(id);
      else if (complete && !p.missing) {
        p.missing = true;
        p.next = p.failures = 0;
      }
    }
  }

  async function readOverview(pc: Machine) {
    const visited = () => rooms.some(r => r.machine === pc.id);
    const early = !visited();
    const refreshing = pc.asked > -Infinity;
    pc.reading = true;
    tried.add(pc.id);
    pc.asked = clock.now();
    if (pc.id === "local" && refreshing && learned) learn();
    let report: PullRequestsOverviewResponse | undefined;
    try {
      report = await files.fetchPullRequestsOverview(false, pc.id);
      apply(pc, report.items, !report.cli_warning);
    } catch {
      report = undefined; // Keep the last cards.
    }
    pc.reading = false;
    pc.loaded = true;
    pc.stale = !report || !!report.cli_warning;
    pc.notice = NOTICES[report?.cli_warning?.code ?? ""];
    pc.failures = pc.stale ? pc.failures + 1 : 0;
    pc.next = pc.asked + backoff(OVERVIEW_MS, pc.failures, MAX_OVERVIEW_BACKOFF_MS);
    if (early && pc.stale) {
      // A read ahead that failed leaves nothing behind. The visit starts afresh, even one that began meanwhile.
      machines.delete(pc.id);
      if (visited()) machineFor(pc.id);
    }
    update();
  }

  // `gh` needs a checkout it can reach. After a failure try the workspace's next pane.
  function paneFor(pc: Machine, p: Pull) {
    const panes = new Set<string>();
    for (const { workspace } of roomsOf(pc, p)) {
      if (p.home.workspace === workspace && p.home.pane) panes.add(p.home.pane);
      for (const agent of Object.values(world().agents)) {
        if (agent.machineId === pc.id && agent.workspaceId === workspace && agent.freshness === "live") panes.add(agent.paneId);
      }
    }
    return [...panes][p.failures % panes.size];
  }

  async function readPull(pc: Machine, p: Pull, card?: Held) {
    const asked = facts(p);
    const at = clock.now();
    reads++;
    p.reading = true;
    try {
      const paneId = paneFor(pc, p);
      if (!paneId) throw new Error("No pane in this workspace");
      const from = card ? reader(AbortSignal.any([owner, card.abort.signal]), Math.min(timeout, CARD_READ_MS)) : files;
      const view = await from.fetchPullRequest({ paneId, directory: null, prNumber: p.number, prRepo: p.repo }, pc.id);
      if (view.number !== p.number) throw new Error("Unexpected pull request");
      if (view.state === "merged" || view.state === "closed") p.ended ??= { state: view.state, at: clock.now() };
      if (p.missing) {
        // Still open, only no longer listed: this read is all there is.
        p.draft = view.draft === true;
        p.checks = checksOf(view);
      }
      p.view = { facts: p.missing ? facts(p) : asked, at, checks: checksOf(view), mergeable: view.mergeable === true, conflicts: view.merge_state === "dirty", details: viewDetails(view) };
      p.failures = 0;
      p.next = p.view.facts === facts(p) ? at + PULL_MS : 0;
    } catch {
      if (!card?.abort.signal.aborted) {
        p.failures++;
        p.next = at + backoff(PULL_MS, p.failures, MAX_PULL_BACKOFF_MS);
      }
    }
    p.reading = false;
    reads--;
    update();
  }

  function update() {
    publish();
    describe();
    cancel?.();
    cancel = undefined;
    if (paused || owner.aborted) return;
    const now = clock.now();
    let wake = Infinity;
    if (held && held.pull.next > now) wake = held.pull.next;
    for (const pc of new Set(rooms.map(r => machines.get(r.machine)!))) {
      for (const [id, p] of pc.pulls) {
        if (!p.ended) continue;
        if (now >= p.ended.at + STAMP_MS) pc.pulls.delete(id);
        else wake = Math.min(wake, p.ended.at + STAMP_MS);
      }
      if (pc.reading) continue;
      if (now >= pc.next) {
        void readOverview(pc);
        continue;
      }
      wake = Math.min(wake, pc.next);
      if (pc.stale) continue;
      // The top of every board comes before the end of any.
      const queue = rooms.filter(r => r.machine === pc.id).flatMap(r => candidates(pc, r).map((p, place) => ({ p, place })));
      for (const { p } of queue.sort((a, b) => a.place - b.place)) {
        if (p.reading) continue;
        if (now < p.next) wake = Math.min(wake, p.next);
        else if (reads < MAX_READS) void readPull(pc, p);
      }
    }
    // Only once this floor has everything it asked for.
    if (!reads && ![...machines.values()].some(pc => pc.reading)) {
      const id = ahead.find(id => !machines.has(id) && !tried.has(id));
      if (id) void readOverview(machineFor(id));
    }
    if (wake < Infinity) cancel = clock.wait(wake - now, update);
  }

  return (msg: PullsRequest) => {
    if (owner.aborted) return;
    if (msg.type === "prs.open") return pickUp(msg);
    if (msg.type === "prs.close") return held?.id === msg.id ? putBack() : undefined;
    if (!Array.isArray(msg.rooms)) return;
    const now = clock.now();
    const next = new Map<string, Room>();
    for (const room of msg.rooms.slice(0, MAX_ROOMS)) {
      const { machine_id: machine, workspace_id: workspace } = room ?? {};
      if (!machineId(machine) || typeof workspace !== "string" || !workspace || workspace.length > 256) continue;
      const page = Number.isSafeInteger(room.page) && room.page! >= 0 && room.page! <= MAX_PAGE ? room.page! : 0;
      const known = rooms.find(r => r.machine === machine && r.workspace === workspace);
      const pc = machineFor(machine);
      // Arriving or coming back doesn't wait out a backoff, only the normal interval.
      if (!known || paused) pc.next = Math.min(pc.next, pc.asked + OVERVIEW_MS);
      next.set(`${machine}/${workspace}`, { ...(known ?? { machine, workspace, since: now, order: [] }), page, sent: "" });
    }
    rooms = [...next.values()];
    ahead = Array.isArray(msg.ahead) ? msg.ahead.slice(0, MAX_AHEAD).filter(machineId) : [];
    paused = msg.paused !== false;
    if (!paused && !learned && rooms.some(r => r.machine === "local")) {
      learned = true;
      learn();
    }
    update();
  };
}
