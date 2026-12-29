import { requestId } from "../ipc/ids";
import { checkDetails, githubUrl, pageFields } from "../ipc/pull-details";
import { backoff, cardOrder, cardStatus, pageOf, pullId, CARDS, MAX_ITEMS, MAX_PAGE, MAX_READS, MAX_ROOMS, MAX_TITLE_CHARS, ORDER,
  OVERVIEW_MS, PULL_MS, REVIEWS, STAMP_MS, type PullsRequest, type WatchRequest } from "../ipc/pulls";
import type { Send } from "../ipc/server";
import { sanitizeText } from "../model";
import { exec, execDeadline, type ExecPlace } from "./exec";
import type { HcTerminals } from "./terminal";

const LIST = "number,url,title,isDraft,reviewDecision,mergeStateStatus,statusCheckRollup";
const VIEW = `${LIST},state,author,headRefName,baseRefName,body,additions,deletions,changedFiles,createdAt`;
const GH_ENV = { GH_PROMPT_DISABLED: "1" };
const data = (value: unknown) => value && typeof value === "object" && !Array.isArray(value) ? value as Record<string, unknown> : undefined;

function checksOf(value: unknown) {
  if (!Array.isArray(value)) return;
  return value.map(item => {
    const check = data(item);
    const state = check?.__typename === "StatusContext" ? check.state : check?.status === "COMPLETED" ? check.conclusion : check?.status;
    const name = check?.name ?? check?.context;
    if (typeof state !== "string") return { name, state: "unknown" };
    if (["SUCCESS", "NEUTRAL", "SKIPPED"].includes(state)) return { name, state: "pass" };
    if (["FAILURE", "ERROR", "CANCELLED", "TIMED_OUT", "ACTION_REQUIRED", "STALE", "STARTUP_FAILURE"].includes(state)) return { name, state: "fail" };
    return { name, state: ["EXPECTED", "PENDING", "QUEUED", "IN_PROGRESS", "WAITING", "REQUESTED"].includes(state) ? "pending" : "unknown" };
  });
}

export function mapPull(value: unknown) {
  const item = data(value);
  if (!item || typeof item.number !== "number" || !Number.isSafeInteger(item.number) || item.number < 1 ||
    typeof item.title !== "string" || typeof item.isDraft !== "boolean") return;
  const url = githubUrl(item.url);
  const repo = url && /^https:\/\/github\.com\/([\w.-]+\/[\w.-]+)\/pull\/(\d+)\/?$/.exec(url);
  if (!repo || repo[2] !== String(item.number)) return;
  const canonical = `https://github.com/${repo[1]!.toLowerCase()}/pull/${item.number}`;
  const checks = checksOf(item.statusCheckRollup);
  const summary = checks && checkDetails(checks);
  const review = typeof item.reviewDecision === "string" && Object.hasOwn(REVIEWS, item.reviewDecision) ? item.reviewDecision : null;
  const ready = item.mergeStateStatus === "CLEAN" && (review === "APPROVED" || item.reviewDecision === "" || item.reviewDecision === null)
    && !!checks?.every(check => check.state === "pass");
  const status = cardStatus(item.isDraft, !!summary?.failed, item.mergeStateStatus === "DIRTY", review, ready, !!summary?.running);
  return { id: pullId(canonical), number: item.number, title: sanitizeText(item.title, MAX_TITLE_CHARS) ?? "Untitled",
    url: canonical, status, checks: summary, review: review ? REVIEWS[review] : undefined };
}

export function mapPullDetails(value: unknown) {
  const item = data(value), pull = mapPull(value);
  if (!item || !pull) return;
  return { author: sanitizeText(data(item.author)?.login, 60), head: sanitizeText(item.headRefName, 120),
    base: sanitizeText(item.baseRefName, 120), checks: pull.checks, review: pull.review,
    ...pageFields(item.body, item.additions, item.deletions, item.changedFiles, item.createdAt) };
}

const systemClock = { now: Date.now, wait(ms: number, run: () => void) { const timer = setTimeout(run, ms); return () => clearTimeout(timer); } };
function notice(error: unknown) {
  if (error instanceof GhSignedOut) return "gh_signed_out";
  const failure = data(error);
  // hc reports a missing executable and a missing cwd under the same kind.
  if (failure?.kind === "spawn_failed" && typeof failure.rpcMessage === "string"
    && /^cannot start (?!folder )[^\r\n]+: [^\r\n]+ \(os error 2\)$/.test(failure.rpcMessage)) return "gh_missing";
}
class GhSignedOut extends Error {}
async function gh(scope: HcTerminals, place: ExecPlace, args: string[], signal: AbortSignal): Promise<unknown> {
  const { code, stdout, stderr } = await exec(scope.client, place, ["gh", "pr", ...args], signal, GH_ENV);
  if (code === 4 || code !== 0 && /gh auth login|not logged in|HTTP 401\b/i.test(stderr.toString("utf8"))) throw new GhSignedOut();
  if (code !== 0) throw new Error("GitHub CLI failed");
  return JSON.parse(stdout.toString("utf8"));
}

type Pull = NonNullable<ReturnType<typeof mapPull>>;
type Details = NonNullable<ReturnType<typeof mapPullDetails>>;
type Cached = { pull: Pull; details?: { at: number; listed: Pull; value: Details }; gone?: { slot: number; next: number; failures: number; expires?: number } };
type Board = { place: ExecPlace; cards: Map<string, Cached>; next: number; failures: number; loaded: boolean; notice?: string };
type Room = WatchRequest["rooms"][number] & { key: string; shown: Map<string, number>; sent?: string; board?: Board };
type Held = { room: Room; card: Cached; id: string; read?: AbortController; next: number; failures: number; sent?: string };

export function hcPulls(connection: () => HcTerminals | undefined, send: Send, owner: AbortSignal, clock = systemClock) {
  const cache = new Map<string, Board>();
  const pending = new Set<string>();
  let rooms = new Map<string, Room>(), paused = true, scope = connection(), roster = scope?.roster;
  let held: Held | undefined, cancel: (() => void) | undefined;
  const putBack = () => { held?.read?.abort(); held = undefined; };
  owner.addEventListener("abort", () => { cancel?.(); putBack(); }, { once: true });

  function publish(room: Room, board: Board, offline: boolean) {
    if (!board.loaded && !offline) return;
    const ranked = [...board.cards.values()].filter(card => !card.gone)
      .sort((a, b) => ORDER.indexOf(a.pull.status.state) - ORDER.indexOf(b.pull.status.state) || cardOrder(a.pull, b.pull));
    const pinned = [...board.cards.values()].filter(card => card.gone).sort((a, b) => a.gone!.slot - b.gone!.slot);
    for (const card of pinned) ranked.splice(card.gone!.slot, 0, card);
    const { page, pages, start } = pageOf(room.page ?? 0, ranked.length);
    const shown = ranked.slice(start, start + CARDS);
    room.shown = new Map(shown.map(({ pull }, i) => [pull.id, start + i]));
    const frame = { type: "prs.board", machine_id: room.machine_id, workspace_id: room.workspace_id,
      cards: shown.map(({ pull, gone }) => ({ id: pull.id, title: pull.title, number: pull.number,
        ...(gone?.expires ? { state: "merged" } : pull.status), full: true, ...(gone?.failures && { stale: true }) })),
      more: ranked.slice(start + CARDS).filter(card => !card.gone?.expires).length, ...(pages > 1 && { page, pages }),
      ...(offline || board.failures > 0 ? { stale: true, ...(board.notice && !offline && { notice: board.notice }) } : {}),
    };
    const key = JSON.stringify(frame);
    if (key !== room.sent) { room.sent = key; send(frame); }
  }

  // Room identity changes on pause and floor changes, not on a same-checkout page change.
  function background(room: Room, board: Board, live: HcTerminals, missing?: Cached) {
    pending.add(room.key);
    const valid = () => !owner.aborted && connection() === live && !paused && rooms.get(room.key) === room && room.board === board;
    const signal = AbortSignal.any([owner, execDeadline()]);
    void (async () => {
      try {
        const value = await gh(live, board.place, missing ? ["view", String(missing.pull.number), "--json", "state"]
          : ["list", "--state", "open", "--limit", String(MAX_ITEMS), "--json", LIST], signal);
        if (!valid()) return;
        const now = clock.now();
        if (missing) {
          const state = data(value)?.state;
          if (state === "MERGED") missing.gone!.expires = now + STAMP_MS;
          else if (state === "CLOSED") board.cards.delete(missing.pull.id);
          else if (state === "OPEN") missing.gone = undefined;
          else throw new Error("Invalid pull state");
          if (missing.gone) missing.gone.failures = 0;
          return;
        }
        if (!Array.isArray(value) || value.length > MAX_ITEMS) throw new Error("Invalid pull list");
        const cards = new Map<string, Cached>();
        const updates: [Cached, Pull][] = []; // Commit only a completely valid list.
        for (const item of value) {
          const pull = mapPull(item);
          if (!pull || cards.has(pull.id)) throw new Error("Invalid listed pull");
          const existing = board.cards.get(pull.id) ?? { pull };
          cards.set(pull.id, existing);
          updates.push([existing, pull]);
        }
        for (const [card, pull] of updates) { card.pull = pull; card.gone = undefined; }
        for (const [id, card] of board.cards) {
          if (cards.has(id)) continue;
          const expires = card.gone?.expires;
          // Confirmed stamps outlive the page where they were earned.
          if (expires !== undefined) {
            if (expires > now) cards.set(id, card);
            continue;
          }
          const slot = room.shown.get(id);
          if (slot === undefined) continue;
          card.gone ??= { slot, next: now, failures: 0 };
          cards.set(id, card);
        }
        board.cards = cards;
        board.loaded = true;
        board.failures = 0;
        board.notice = undefined;
        board.next = now + OVERVIEW_MS;
      } catch (error) {
        if (!valid()) return;
        const target = missing?.gone ?? board;
        target.next = clock.now() + backoff(OVERVIEW_MS, ++target.failures, 900_000);
        if (!missing) { board.loaded = true; board.notice = notice(error); }
      } finally { pending.delete(room.key); sync(); }
    })();
  }

  function describe(card: Held, live: HcTerminals, board: Board, now: number) {
    const { pull, details } = card.card;
    if (!card.read && now >= card.next && now >= (details ? details.at + PULL_MS : 0)) {
      const read = card.read = new AbortController();
      const valid = () => held === card && card.read === read;
      const signal = AbortSignal.any([owner, read.signal, execDeadline()]);
      void gh(live, board.place, ["view", String(pull.number), "--json", VIEW], signal).then(value => {
        if (!valid()) return;
        const facts = mapPull(value), details = mapPullDetails(value);
        if (facts?.id !== pull.id || !details || !["OPEN", "CLOSED", "MERGED"].includes(String(data(value)?.state))) throw new Error("Invalid held pull");
        card.card.details = { at: clock.now(), listed: pull, value: details };
        card.failures = 0;
      }).catch(() => {
        if (valid()) card.next = clock.now() + backoff(PULL_MS, ++card.failures, 1_200_000);
      }).finally(() => { if (valid()) { card.read = undefined; sync(); } });
    }
    // A list committed since `view` started supersedes its checks and review, not the description.
    const facts = details?.listed === pull ? details.value : pull;
    const frame = { type: "prs.detail", id: card.id, url: pull.url, ...details?.value, checks: facts.checks, review: facts.review,
      ...(card.read ? { reading: true } : card.failures > 0 ? { failed: true } : {}) };
    const key = JSON.stringify(frame);
    if (key !== card.sent) { card.sent = key; send(frame); }
  }

  function sync() {
    cancel?.();
    if (owner.aborted) return;
    const live = connection();
    if (live !== scope) {
      putBack();
      if (live && live.roster !== roster) { cache.clear(); roster = live.roster; }
      for (const room of rooms.values()) { room.sent = undefined; room.shown.clear(); room.board = undefined; }
      for (const board of cache.values()) board.next = 0;
      scope = live;
    }
    if (paused) return;
    const now = clock.now();
    let wake = Infinity;
    for (const room of rooms.values()) {
      const place = live?.roster.roomCheckout(room.machine_id, room.workspace_id);
      const known = cache.get(room.key);
      if (!place) {
        if (held?.room === room) putBack();
        room.board = undefined;
        if (known && (!live || place === null)) publish(room, known, true);
        else { cache.delete(room.key); room.shown.clear(); }
        continue;
      }
      let board = known;
      if (!board || board.place.cwd !== place.cwd || board.place.on !== place.on) {
        if (held?.room === room) putBack();
        room.shown.clear();
        room.sent = undefined;
        board = { place, cards: new Map(), next: 0, failures: 0, loaded: !!known };
        cache.set(room.key, board);
      }
      room.board = board;
      for (const [id, card] of board.cards) {
        const expires = card.gone?.expires;
        if (expires === undefined) continue;
        if (expires <= now) board.cards.delete(id);
        else wake = Math.min(wake, expires);
      }
      publish(room, board, false);
      if (live && !pending.has(room.key)) {
        const missing = [...room.shown.keys()].map(id => board.cards.get(id)).find(card => card?.gone && !card.gone.expires && card.gone.next <= now);
        if (pending.size < MAX_READS && (board.next <= now || missing)) background(room, board, live, board.next <= now ? undefined : missing);
        else {
          if (board.next > now) wake = Math.min(wake, board.next);
          for (const id of room.shown.keys()) {
            const gone = board.cards.get(id)?.gone;
            if (gone && !gone.expires && gone.next > now) wake = Math.min(wake, gone.next);
          }
        }
      }
      if (held?.room === room && live) {
        if (!room.shown.has(held.card.pull.id) || board.cards.get(held.card.pull.id) !== held.card) putBack();
        else {
          describe(held, live, board, now);
          if (!held.read) wake = Math.min(wake, Math.max(held.next, held.card.details ? held.card.details.at + PULL_MS : 0));
        }
      }
    }
    if (wake < Infinity) cancel = clock.wait(Math.max(0, wake - now), sync);
  }

  function request(msg: PullsRequest) {
    if (owner.aborted) return;
    if (msg.type === "prs.watch") {
      if (!Array.isArray(msg.rooms) || typeof msg.paused !== "boolean") return;
      const next = new Map<string, Room>();
      for (const room of msg.rooms.slice(0, MAX_ROOMS)) {
        if (!room || !requestId(room.machine_id) || typeof room.workspace_id !== "string" || !room.workspace_id || room.workspace_id.length > 256) continue;
        const key = JSON.stringify([room.machine_id, room.workspace_id]);
        if (next.has(key)) continue;
        const previous = rooms.get(key);
        const current: Room = previous && paused === msg.paused ? previous : { ...room, key, shown: previous?.shown ?? new Map() };
        current.page = Number.isInteger(room.page) ? Math.max(0, Math.min(MAX_PAGE, room.page!)) : 0;
        current.sent = undefined;
        next.set(key, current);
      }
      rooms = next;
      paused = msg.paused;
      const room = held && rooms.get(held.room.key);
      if (!room) putBack();
      else if (held) {
        held.room = room;
        if (paused) { held.read?.abort(); held.read = undefined; }
      }
    } else if (msg.type === "prs.close") {
      if (held?.id === msg.id) putBack();
    } else {
      if (paused || !requestId(msg.id)) return;
      const room = rooms.get(JSON.stringify([msg.machine_id, msg.workspace_id]));
      const card = room?.board?.cards.get(msg.card_id);
      const place = room && connection()?.roster.roomCheckout(room.machine_id, room.workspace_id);
      if (!room || !card || !room.shown.has(msg.card_id) || !place || place.cwd !== room.board?.place.cwd || place.on !== room.board?.place.on) return;
      putBack();
      held = { room, card, id: msg.id, next: 0, failures: 0 };
    }
    sync();
  }

  return { request, sync };
}
