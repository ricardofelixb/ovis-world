import { createHostClient, type OvisTransport } from "@ovis/sdk/host";
import { createHttpTransport, type HttpTransportOptions } from "@ovis/sdk/core";
import type { AgentRecord } from "../model";
import { seenFinishBody, seenFinishKey, type SeenFinish } from "./world";

export async function readSeen(transport: OvisTransport, signal: AbortSignal): Promise<SeenFinish[]> {
  try {
    const response = await transport.fetch("/api/seen", { signal });
    if (!response.ok) return [];
    const { finishes } = await response.json() as { finishes?: unknown };
    if (!Array.isArray(finishes)) return [];
    return finishes.flatMap(raw => {
      const finish = seenFinishBody(raw);
      if (!finish) return [];
      const { pc, pane, epoch, id } = finish;
      return [{ pc, pane, epoch, id }];
    });
  } catch {
    return []; // Optional owner-only route. Do not tear down working observe streams.
  }
}

// Never mark optimistically: permission to read a pane need not include sharing seen.
export function focusReceipts(config: HttpTransportOptions) {
  const host = createHostClient(createHttpTransport(config));
  const sent = new Map<string, number>();
  return (agent: AgentRecord | undefined, raw: unknown) => {
    if (agent?.freshness !== "live" || agent.helper || agent.parentKey || !agent.capabilities.seen ||
        agent.attention !== "done" || agent.finishSeen) return;
    const finish = agent.finish;
    const request = seenFinishBody(raw);
    if (!finish || !request || finish.id !== request.id || seenFinishKey(finish) !== seenFinishKey(request)) return;
    const key = seenFinishKey(finish);
    if ((sent.get(key) ?? 0) >= finish.id) return;
    sent.set(key, finish.id);
    void host.panes.shareSeen(finish, "new", "local").catch(() => {});
  };
}
