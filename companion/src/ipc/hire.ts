import type { WorldModel } from "../model";
import { createHttpTransport, type HttpTransportOptions } from "../ovis/sdk";
import { hireCatalog, hireId } from "../ovis/hire";
import type { Send } from "./server";

export type HireRequest = { type: "hire.options"; id: string };

export function hireDesk(config: HttpTransportOptions | null, send: Send, owner: AbortSignal, world: () => WorldModel) {
  const transport = config && createHttpTransport(config);
  return async (msg: HireRequest) => {
    const { id } = msg;
    if (!hireId(id) || owner.aborted) return;
    const signal = AbortSignal.any([owner, AbortSignal.timeout(10_000)]);
    const catalog = transport && Object.keys(msg).length === 3 ? await hireCatalog(transport, world, signal)
      : { machines: [], error: "unavailable" };
    if (!owner.aborted) send({ type: "hire.catalog", id, ...catalog });
  };
}
