import { hireId } from "../ovis/hire";
import { createHttpTransport, type HttpTransportOptions } from "../ovis/sdk";
import { readUsage, type UsageRead } from "../ovis/usage";
import type { Send } from "./server";

export type UsageRequest = { type: "usage.read"; id: string };

// A cold host asks each provider first, for up to 15s.
export function usageReader(config: HttpTransportOptions | null, send: Send, owner: AbortSignal, timeout = 20_000) {
  const transport = config && createHttpTransport(config);
  const seen = new Set<string>();
  let reading: Promise<UsageRead> | undefined;

  return async ({ id }: UsageRequest) => {
    if (!hireId(id) || owner.aborted || seen.has(id)) return;
    // Reads change nothing, so forgetting old ids is safe.
    if (seen.size >= 4096) seen.clear();
    seen.add(id);
    if (!transport) return send({ type: "usage.report", id, plans: [], error: "unavailable" });
    reading ??= readUsage(transport, AbortSignal.any([owner, AbortSignal.timeout(timeout)])).finally(() => reading = undefined);
    const usage = await reading;
    if (!owner.aborted) send({ type: "usage.report", id, ...usage });
  };
}
