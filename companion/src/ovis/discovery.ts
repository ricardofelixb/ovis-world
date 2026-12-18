import { setTimeout as delay } from "node:timers/promises";
import { createOvisClient, isOvisError, type MachineClient } from "@ovis/sdk/index";
import { readSnapshot, type OvisTransport } from "@ovis/sdk/transport";
import type { OvisEvent } from "../model";
import { configuredHost } from "./connect";
import type { SessionSnapshot } from "./protocol";

type Publish = (event: OvisEvent) => void;
const now = () => Math.floor(performance.now());

async function observe(pc: MachineClient, name: string, transport: OvisTransport, signal: AbortSignal, publish: Publish) {
  const id = pc.id;
  async function refresh(snapshot?: SessionSnapshot) {
    const [sessions, current] = await Promise.all([
      pc.sessions.list({ signal }), snapshot ?? readSnapshot(transport, id, { signal }),
    ]);
    const rows = sessions.map(row => {
      const pane = current.panes.find(p => p.pane_id === row.paneId && p.terminal_id === row.terminalId);
      return { ...row, displayLabel: pane?.label || row.label, parent_pane_id: pane?.parent_pane_id,
        changed_at: pane?.changed_at, finish_id: pane?.finish_id, finish_epoch: current.finish_epoch };
    });
    if (!signal.aborted) publish({ kind: "roster", at: now(), machine: { id, name, state: "connected", rows } });
  }
  // Subscribe before listing so changes during the passive read stay queued.
  for await (const event of pc.events({ signal, role: "observe" })) {
    if (signal.aborted || event.kind === "missed") return;
    if (event.kind === "snapshot") await refresh(event.snapshot);
    else if (event.kind === "frame") {
      const { frame } = event;
      switch (frame.type) {
        case "pane-status": publish({ kind: "frame", at: now(), machineId: id, frame }); break;
        case "session-changed": case "pane-exited": case "pane-moved": case "terminals-lost": await refresh(); break;
      }
    }
  }
}

export async function discover(owner: AbortSignal, publish: Publish, state: (value: string) => void,
  env?: Parameters<typeof configuredHost>[0]) {
  const config = await configuredHost(env).catch(() => null);
  if (!config) return state("Ovis not configured");
  while (!owner.aborted) {
    const client = createOvisClient({ ...config, fapMode: "read" });
    const scope = new AbortController();
    const signal = AbortSignal.any([scope.signal, owner]);
    try {
      const { machines } = await client.machines.list({ signal });
      if (signal.aborted) return;
      publish({ kind: "snapshot", at: now(), machines: machines.map(({ id, name, state }) => ({ id, name, state, rows: [] })) });
      state("connected");
      const streams = machines.filter(m => m.state === "connected").map(m => observe(client.machine(m.id), m.name, client.transport, signal, publish));
      // Machine membership can change even when no pane stream is active.
      const membership = (async () => {
        const key = (list: typeof machines) => JSON.stringify(list.map(m => [m.id, m.name, m.state]));
        while (!signal.aborted) {
          await delay(5000, undefined, { signal });
          if (signal.aborted || key((await client.machines.list({ signal })).machines) !== key(machines)) break;
        }
      })();
      await Promise.race([...streams, membership]);
    } catch (error) {
      if (isOvisError(error) && (error.kind === "unauthorized" || error.code === "token_required")) {
        publish({ kind: "drop", at: now() });
        return state("Ovis needs a token");
      }
    } finally {
      scope.abort();
      await client.close();
    }
    if (owner.aborted) return;
    publish({ kind: "drop", at: now() });
    state("reconnecting");
    await delay(1000, undefined, { signal: owner }).catch(() => {});
  }
}
