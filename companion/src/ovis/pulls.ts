import { createHash } from "node:crypto";
import type { PullRequestOverviewItem, PullRequestsOverviewResponse, PullRequestView } from "@ovis/protocol/pull-request";
import { createHttpTransport, type HttpTransportOptions } from "@ovis/sdk/core";
import { createHostClient } from "@ovis/sdk/host";
import type { Send } from "../ipc/server";
import { sanitizeText, type WorldModel } from "../model";

export interface PullsRequest { rooms: { machine_id: string; workspace_id: string }[]; paused: boolean }

// Every read runs `gh` on the room's PC.
const OVERVIEW_MS = 120_000;
const PULL_MS = 300_000;
const MAX_OVERVIEW_BACKOFF_MS = 900_000;
const MAX_PULL_BACKOFF_MS = 1_200_000;
const STAMP_MS = 180_000;
const MAX_READS = 2;
const MAX_ROOMS = 3;
const MAX_ITEMS = 500;
const CARDS = 8;
// Reads go a little past the shown cards, or a ready one could hide behind the overflow.
const CANDIDATES = 20;
const MAX_TITLE_CHARS = 120;
const REPO = /^[\w-][\w.-]{0,99}\/[\w-][\w.-]{0,99}$/;
const NOTICES: Record<string, string> = { gh_missing: "gh_missing", gh_signed_out: "gh_signed_out" };
const ORDER = ["ready", "blocked", "waiting", "draft"] as const;

interface Room { machine: string; workspace: string; since: number; order: string[]; sent: string }
interface Pull {
  id: string; repo: string; number: number; title: string;
  draft: boolean; checks: string; review: string | null;
  workspaces: (string | null)[];
  /** The branch's own workspace and a pane in it. */
  home: { workspace: string | null; pane: string | null };
  /** When the overview last listed it as open. */
  seen: number;
  missing: boolean;
  /** What its own read said, and the overview facts it was read for. */
  view?: { facts: string; at: number; checks: string; mergeable: boolean; conflicts: boolean };
  next: number; failures: number; reading: boolean;
  ended?: { state: "merged" | "closed"; at: number };
}
interface Machine {
  id: string; pulls: Map<string, Pull>; asked: number; next: number;
  failures: number; reading: boolean; loaded: boolean; stale: boolean; notice?: string;
}

const facts = (p: Pull) => `${p.draft}|${p.checks}|${p.review}`;
const failing = (p: Pull) => p.checks === "fail" || p.review === "CHANGES_REQUESTED";
const checksOf = (view: PullRequestView) => ["fail", "pending"].find(state => view.checks.some(c => c.state === state)) ?? "pass";
const machineId = (id: unknown): id is string => typeof id === "string" && /^[\w.-]{1,128}$/.test(id) && !/^\.+$/.test(id);
const backoff = (every: number, failures: number, most: number) => Math.min(most, every * 2 ** Math.max(0, failures - 1));

function lamp(p: Pull, now: number): typeof ORDER[number] {
  if (p.draft) return "draft";
  // Its own read counts until the overview tells something new.
  const view = p.view?.facts === facts(p) ? p.view : undefined;
  if (failing(p) || p.view?.conflicts || view?.checks === "fail") return "blocked";
  // GitHub also calls it mergeable while optional checks run. Never ready on the overview's word or on an old read.
  return view?.mergeable && view.checks === "pass" && p.checks !== "pending" && now - view.at < 2 * PULL_MS ? "ready" : "waiting";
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
  const { files } = createHostClient({
    fetch: (path, init) => transport.fetch(path, { ...init, signal: AbortSignal.any([owner, AbortSignal.timeout(timeout)]) }),
  });
  const machines = new Map<string, Machine>();
  let rooms: Room[] = [];
  let paused = true;
  let reads = 0;
  let cancel: (() => void) | undefined;
  owner.addEventListener("abort", () => cancel?.(), { once: true });

  const roomsOf = (pc: Machine, p: Pull) => rooms.filter(r => r.machine === pc.id && p.workspaces.includes(r.workspace));

  function visible(room: Room, p: Pull, now: number) {
    if (!p.workspaces.includes(room.workspace)) return false;
    // A stamp is for a merge the player was here for, not for one that was already done.
    return !p.ended || p.ended.state === "merged" && now < p.ended.at + STAMP_MS &&
      p.ended.at >= room.since && p.seen >= room.since - OVERVIEW_MS;
  }

  function sorted(pc: Machine, room: Room) {
    const now = clock.now();
    const rank = (p: Pull) => ORDER.indexOf(lamp(p, now));
    return [...pc.pulls.values()].filter(p => visible(room, p, now))
      .sort((a, b) => rank(a) - rank(b) || b.number - a.number || (a.id < b.id ? -1 : 1));
  }

  // The overview can't show conflicts, and leaving it doesn't prove a merge.
  const candidates = (pc: Machine, room: Room) => sorted(pc, room).slice(0, CANDIDATES)
    .filter(p => !p.ended && (p.missing || !p.draft && !failing(p)));

  /** The room's cards in order. One that merged, or left the list and isn't confirmed yet, keeps its slot. */
  function arranged(pc: Machine, room: Room) {
    const now = clock.now();
    const slots = room.order.slice(0, CARDS);
    const keeps = (p: Pull) => slots.includes(p.id) && (p.ended || p.missing && (p.reading || p.failures > 0 || p.next <= now));
    const pulls = sorted(pc, room).filter(p => !p.ended || slots.includes(p.id));
    const order = pulls.filter(p => !keeps(p));
    for (const [slot, id] of slots.entries()) {
      const kept = pulls.find(p => p.id === id && keeps(p));
      if (kept) order.splice(slot, 0, kept);
    }
    return order;
  }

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
      const shown = room.order.slice(0, CARDS).map(id => pc.pulls.get(id)!);
      const board = {
        type: "prs.board", machine_id: room.machine, workspace_id: room.workspace,
        cards: shown.map(p => ({
          id: p.id, number: p.number, title: p.title, state: p.ended ? "merged" : lamp(p, now),
          ...(p.failures > 0 && (p.missing || p.view) && { stale: true }),
        })),
        more: pulls.filter(p => !p.ended && !shown.includes(p)).length,
        ...(pc.stale && { stale: true }),
        ...(pc.notice && { notice: pc.notice }),
      };
      const frame = JSON.stringify(board);
      if (frame === room.sent) continue;
      room.sent = frame;
      send(board);
    }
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
    pc.reading = true;
    pc.asked = clock.now();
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

  async function readPull(pc: Machine, p: Pull) {
    const asked = facts(p);
    const at = clock.now();
    reads++;
    p.reading = true;
    try {
      const paneId = paneFor(pc, p);
      if (!paneId) throw new Error("No pane in this workspace");
      const view = await files.fetchPullRequest({ paneId, directory: null, prNumber: p.number, prRepo: p.repo }, pc.id);
      if (view.number !== p.number) throw new Error("Unexpected pull request");
      if (view.state === "merged" || view.state === "closed") p.ended = { state: view.state, at: clock.now() };
      if (p.missing) {
        // Still open, only no longer listed: this read is all there is.
        p.draft = view.draft === true;
        p.checks = checksOf(view);
      }
      p.view = { facts: p.missing ? facts(p) : asked, at, checks: checksOf(view), mergeable: view.mergeable === true, conflicts: view.merge_state === "dirty" };
      p.failures = 0;
      p.next = p.view.facts === facts(p) ? at + PULL_MS : 0;
    } catch {
      p.failures++;
      p.next = at + backoff(PULL_MS, p.failures, MAX_PULL_BACKOFF_MS);
    }
    p.reading = false;
    reads--;
    update();
  }

  function update() {
    publish();
    cancel?.();
    cancel = undefined;
    if (paused || owner.aborted) return;
    const now = clock.now();
    let wake = Infinity;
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
      for (const p of rooms.filter(r => r.machine === pc.id).flatMap(r => candidates(pc, r))) {
        if (p.reading) continue;
        if (now < p.next) wake = Math.min(wake, p.next);
        else if (reads < MAX_READS) void readPull(pc, p);
      }
    }
    if (wake < Infinity) cancel = clock.wait(wake - now, update);
  }

  return (msg: PullsRequest) => {
    if (owner.aborted || !Array.isArray(msg.rooms)) return;
    const now = clock.now();
    const next = new Map<string, Room>();
    for (const room of msg.rooms.slice(0, MAX_ROOMS)) {
      const { machine_id: machine, workspace_id: workspace } = room ?? {};
      if (!machineId(machine) || typeof workspace !== "string" || !workspace || workspace.length > 256) continue;
      const known = rooms.find(r => r.machine === machine && r.workspace === workspace);
      const pc = machines.get(machine) ?? { id: machine, pulls: new Map(), asked: -Infinity, next: 0, failures: 0, reading: false, loaded: false, stale: false };
      machines.set(machine, pc);
      // Arriving or coming back doesn't wait out a backoff, only the normal interval.
      if (!known || paused) pc.next = Math.min(pc.next, pc.asked + OVERVIEW_MS);
      next.set(`${machine}/${workspace}`, { ...(known ?? { machine, workspace, since: now, order: [] }), sent: "" });
    }
    rooms = [...next.values()];
    paused = msg.paused !== false;
    update();
  };
}
