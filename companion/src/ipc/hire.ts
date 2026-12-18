import type { WorldModel } from "../model";
import { createHttpTransport, type HttpTransportOptions } from "../ovis/sdk";
import { createHire, hireCatalog, hireId, type HireMachine, type Selection } from "../ovis/hire";
import type { Send } from "./server";

export type HireRequest = { type: "hire.options"; id: string } | ({ type: "hire.create"; id: string } & Selection);
const createFields = new Set(["v", "type", "id", "machine_id", "workspace_id", "kind", "first_message"]);

export function hireDesk(config: HttpTransportOptions | null, send: Send, owner: AbortSignal, world: () => WorldModel) {
  const transport = config && createHttpTransport(config);
  const seen = new Set<string>();
  let offered: HireMachine[] = [];
  let busy = false;
  return async (msg: HireRequest) => {
    const { id } = msg;
    if (!hireId(id) || owner.aborted || seen.has(id)) return;
    // Never evict a replay guard while its authenticated link is alive.
    const unavailable = !transport || busy || seen.size >= 4096;
    if (seen.size < 4096) seen.add(id);
    if (unavailable) {
      send(msg.type === "hire.options" ? { type: "hire.catalog", id, machines: [], error: "unavailable" }
        : { type: "hire.result", id, status: "unavailable" });
      return;
    }
    busy = true;
    const previous = offered;
    offered = [];
    // The host can wait 10s for the shell and 60s for the agent to start.
    const signal = AbortSignal.any([owner, AbortSignal.timeout(msg.type === "hire.options" ? 10_000 : 90_000)]);
    try {
      if (msg.type === "hire.options") {
        const catalog = Object.keys(msg).length === 3 ? await hireCatalog(transport, world, signal)
          : { machines: [], error: "denied" };
        offered = catalog.machines;
        if (!owner.aborted) send({ type: "hire.catalog", id, ...catalog });
      } else {
        const result = Object.keys(msg).every(key => createFields.has(key))
          ? await createHire(transport, world, signal, previous, msg) : { status: "denied" };
        if (!owner.aborted) send({ type: "hire.result", id, ...result });
      }
    } finally {
      busy = false;
    }
  };
}
