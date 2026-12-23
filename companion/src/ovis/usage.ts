import { USAGE_PROVIDER_IDS, type ProviderUsage, type UsageWindow } from "@ovis/protocol/usage";
import { createNativeClient, isOvisError, type OvisTransport } from "@ovis/sdk/core";
import { displayName } from "./hire";

const MAX_PLANS = 32;
const MAX_WINDOWS = 16;
const MAX_NAME_CHARS = 40;
const KINDS: readonly string[] = ["session", "day", "week", "month"];
const PROBLEMS: readonly string[] = ["expired", "rate_limited", "failed", "locked"];

/** One subscription, without its account, account key or source PC. */
export interface UsagePlan {
  provider: string;
  plan?: string;
  problem?: string;
  age_ms?: number;
  windows: { kind: string; scope?: string; used_percent: number; resets_in_ms?: number }[];
}
export interface UsageRead { plans: UsagePlan[]; error?: "denied" | "unavailable" }

// Plan and limit names are the provider's text. An email there would name the account.
function shortName(value: string, fallback: string) {
  const name = displayName(value, fallback);
  return name.includes("@") ? fallback : name.slice(0, MAX_NAME_CHARS).replace(/\p{Cs}/gu, "").trimEnd();
}

function planWindows(windows: readonly UsageWindow[], now: number): UsagePlan["windows"] {
  return windows.filter(w => KINDS.includes(w.kind) && Number.isFinite(w.used_percent)).map(w => {
    const resets = Date.parse(w.resets_at ?? "");
    return {
      kind: w.kind,
      ...(w.scope !== null && { scope: shortName(w.scope, "Some models") }),
      used_percent: Math.min(100, Math.max(0, w.used_percent)),
      ...(Number.isFinite(resets) && { resets_in_ms: Math.max(0, resets - now) }),
    };
    // Tightest first, so the cap never drops the limit that matters.
  }).sort((a, b) => b.used_percent - a.used_percent).slice(0, MAX_WINDOWS);
}

function usagePlan(row: ProviderUsage, now: number): UsagePlan {
  const plan = row.plan && shortName(row.plan, "");
  const problem = row.problem ? PROBLEMS.includes(row.problem) ? row.problem : "failed" : row.recorded?.stale && "stale";
  const checked = Date.parse(row.checked_at ?? "");
  return {
    provider: row.id,
    ...(plan && { plan }),
    ...(problem && { problem }),
    ...(Number.isFinite(checked) && { age_ms: Math.max(0, now - checked) }),
    windows: planWindows(row.windows, now),
  };
}

function better(a: ProviderUsage, b: ProviderUsage) {
  if (!a.problem !== !b.problem) return !a.problem;
  return (Date.parse(a.checked_at ?? "") || 0) > (Date.parse(b.checked_at ?? "") || 0);
}

// A CLI sign-in and a hub can both report one account.
function distinct(rows: readonly ProviderUsage[]) {
  const accounts = new Map<unknown, ProviderUsage>();
  for (const row of rows) {
    const account = row.same_account ? `${row.id}:${row.same_account}` : row;
    const known = accounts.get(account);
    if (!known || better(row, known)) accounts.set(account, row);
  }
  return [...accounts.values()];
}

export async function readUsage(transport: OvisTransport, signal: AbortSignal): Promise<UsageRead> {
  try {
    // Hosts leave out newer providers unless they are named.
    const report = await createNativeClient({ transport }).usage.quotas({ providers: USAGE_PROVIDER_IDS, signal });
    const server = Date.parse(report.server_time ?? "");
    const now = Number.isFinite(server) ? server : Date.now();
    const known = report.providers.filter(row => USAGE_PROVIDER_IDS.includes(row.id));
    return { plans: distinct(known).slice(0, MAX_PLANS).map(row => usagePlan(row, now)) };
  } catch (error) {
    const denied = isOvisError(error) && (error.kind === "unauthorized" || error.kind === "forbidden");
    return { plans: [], error: denied ? "denied" : "unavailable" };
  }
}
