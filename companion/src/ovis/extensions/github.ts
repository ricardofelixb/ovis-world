import type { OvisTransport } from "@ovis/sdk/core";

const PULL = "/api/fork/github/pull";
const PROBE_MS = 5000;

/** What a fork host's pull request page adds to the official read. Its values are untrusted. */
export type PullPage = Partial<Record<"body" | "additions" | "deletions" | "changed_files" | "created_at", unknown>>;

/** Pull request pages that only fork hosts serve, and only for their own PC. */
export function pullPages(transport: OvisTransport) {
  let served: Promise<boolean> | undefined;
  let learning: Promise<void> | undefined;
  const accounts = new Map<string, string>();

  async function read<T>(path: string, signal: AbortSignal) {
    const response = await transport.fetch(path, { signal });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    return await response.json() as T;
  }

  // Asked once. Where the route exists, it refuses a request without parameters before it runs `gh`.
  const probe = (signal: AbortSignal) => served ??= transport.fetch(PULL, { signal: AbortSignal.any([signal, AbortSignal.timeout(PROBE_MS)]) }).then(response => {
    void response.body?.cancel();
    return response.status === 400;
  }, () => false);

  async function list(signal: AbortSignal) {
    if (!await probe(signal)) return;
    const lists = await read<Record<string, unknown>>(`${PULL}s`, signal);
    for (const row of [lists.review, lists.yours, lists.team].flatMap(rows => Array.isArray(rows) ? rows : [])) {
      if (typeof row?.repository === "string" && typeof row.account === "string") accounts.set(row.repository.toLowerCase(), row.account);
    }
  }

  return {
    /** Reads which repositories the PC's accounts list. Does nothing on official Ovis. */
    learn: (signal: AbortSignal) => learning ??= list(signal).catch(() => {}).finally(() => { learning = undefined; }),

    /** Whether `page` can be read for this repository. */
    has: (repo: string) => accounts.has(repo.toLowerCase()),

    page: (repo: string, number: number, signal: AbortSignal) =>
      read<PullPage>(`${PULL}?${new URLSearchParams({ repo, number: String(number), account: accounts.get(repo.toLowerCase()) ?? "" })}`, signal),
  };
}
