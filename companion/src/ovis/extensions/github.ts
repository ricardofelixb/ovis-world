import type { OvisTransport } from "@ovis/sdk/core";

const PULL = "/api/fork/github/pull";

/** What a fork host's pull request page adds to the official read. Its values are untrusted. */
export type PullPage = Partial<Record<"body" | "additions" | "deletions" | "changed_files" | "created_at", unknown>>;

/** Pull request pages that only fork hosts serve, and only for their own PC. */
export function pullPages(transport: OvisTransport) {
  let served: Promise<boolean> | undefined;
  const accounts = new Map<string, string>();

  async function read<T>(path: string, signal: AbortSignal) {
    const response = await transport.fetch(path, { signal });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    return await response.json() as T;
  }

  return {
    /** Asked once. Where the route exists, it refuses a request without parameters before it runs `gh`. */
    served: (signal: AbortSignal) => served ??= transport.fetch(PULL, { signal }).then(response => {
      void response.body?.cancel();
      return response.status === 400;
    }, () => false),

    /** Undefined when none of the PC's accounts lists the repository. */
    async page(repo: string, number: number, signal: AbortSignal): Promise<PullPage | undefined> {
      const key = repo.toLowerCase();
      if (!accounts.has(key)) {
        const lists = await read<Record<string, unknown>>(`${PULL}s`, signal);
        for (const row of [lists.review, lists.yours, lists.team].flatMap(rows => Array.isArray(rows) ? rows : [])) {
          if (typeof row?.repository === "string" && typeof row.account === "string") accounts.set(row.repository.toLowerCase(), row.account);
        }
      }
      const account = accounts.get(key);
      return account ? read(`${PULL}?${new URLSearchParams({ repo, number: String(number), account })}`, signal) : undefined;
    },
  };
}
