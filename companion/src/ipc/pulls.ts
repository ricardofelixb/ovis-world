import { createHash } from "node:crypto";

export interface WatchRequest { type: "prs.watch"; rooms: { machine_id: string; workspace_id: string; page?: number }[]; paused: boolean; ahead?: string[] }
export interface OpenRequest { type: "prs.open"; id: string; machine_id: string; workspace_id: string; card_id: string; full?: true }
export type PullsRequest = WatchRequest | OpenRequest | { type: "prs.close"; id: string };

export const OVERVIEW_MS = 120_000;
export const PULL_MS = 300_000;
export const STAMP_MS = 180_000;
export const MAX_READS = 4;
export const MAX_ROOMS = 3;
export const MAX_ITEMS = 500;
export const CARDS = 8;
export const MAX_PAGE = 64;
export const MAX_TITLE_CHARS = 120;
export const REVIEWS: Record<string, string> = { APPROVED: "approved", CHANGES_REQUESTED: "changes_requested", REVIEW_REQUIRED: "required" };
export const ORDER = ["ready", "blocked", "waiting", "draft"] as const;
export const backoff = (every: number, failures: number, most: number) => Math.min(most, every * 2 ** Math.max(0, failures - 1));
export const pullId = (identity: string) => createHash("sha256").update(identity).digest("hex").slice(0, 16);

export type CardStatus = { state: typeof ORDER[number]; reason?: string };
export function cardStatus(draft: boolean, failed: boolean, conflicts: boolean, review: string | null, ready: boolean, pending: boolean): CardStatus {
  if (draft) return { state: "draft" };
  if (failed) return { state: "blocked", reason: "checks_failed" };
  if (conflicts) return { state: "blocked", reason: "conflicts" };
  if (review === "CHANGES_REQUESTED") return { state: "blocked", reason: "changes_requested" };
  if (ready && !pending) return { state: "ready" };
  if (pending) return { state: "waiting", reason: "checks" };
  return { state: "waiting", ...(review === "REVIEW_REQUIRED" && { reason: "review" }) };
}

export const cardOrder = (a: { id: string; number: number }, b: typeof a) => b.number - a.number || (a.id < b.id ? -1 : 1);
export function pageOf(wanted: number, count: number) {
  const pages = Math.max(1, Math.ceil(count / CARDS));
  const page = Math.min(wanted, pages - 1);
  return { page, pages, start: page * CARDS };
}
