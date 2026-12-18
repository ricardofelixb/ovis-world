import { setTimeout as delay } from "node:timers/promises";
import { createOvisClient, isOvisError, type MachineClient } from "@ovis/sdk/index";
import { createHostClient } from "@ovis/sdk/host";
import { seenFinishBody, seenFinishKey, type SeenFinish } from "./world";
import { readSnapshot, type OvisTransport } from "@ovis/sdk/transport";
import type { AgentRecord, OvisEvent } from "../model";
import { configuredHost } from "./connect";
import type { SessionSnapshot } from "./protocol";

type Publish = (event: OvisEvent) => void;
const now = () => Math.floor(performance.now());

// Never mark optimistically: permission to read a pane need not include sharing seen.
export function focusReceipts(transport: OvisTransport) {
  const host = createHostClient(transport);
  const sent = new Map<string, number>();
  return (agent: AgentRecord | undefined, raw: unknown) => {
    if (agent?.freshness !== "live" || !agent.capabilities.seen || agent.attention !== "done" || agent.finishSeen) return;
    const finish = agent.finish;
    const request = seenFinishBody(raw);
    if (!finish || !request || finish.id !== request.id || seenFinishKey(finish) !== seenFinishKey(request)) return;
    const key = seenFinishKey(finish);
    if ((sent.get(key) ?? 0) >= finish.id) return;
    sent.set(key, finish.id);
    void host.panes.shareSeen(finish, "new", "local").catch(() => {});
  };
}

async function observe(pc: MachineClient, name: string, transport: OvisTransport, signal: AbortSignal, publish: Publish) {
  const id = pc.id;
  async function refresh(snapshot?: SessionSnapshot) {
    const [sessions, current] = await Promise.all([
      pc.sessions.list({ signal }), snapshot ?? readSnapshot(transport, id, { signal }),
    ]);
    const rows = sessions.map(row => {
      const pane = current.panes.find(p => p.pane_id === row.paneId && p.terminal_id === row.terminalId);
      return { ...row, displayLabel: pane?.label || row.label, parent_pane_id: pane?.parent_pane_id,
        changed_at: pane?.changed_at ?? (pane?.core_status_time?.state === row.status ? pane.core_status_time.status_ms : undefined),
        finish_id: pane?.finish_id, finish_epoch: current.finish_epoch };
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
        case "machine-event":
          if (id === "local" && frame.event.type === "seen") publish({ kind: "seen", at: now(), finishes: frame.event.finishes });
          break;
        case "pane-status": publish({ kind: "frame", at: now(), machineId: id, frame }); break;
        case "session-changed": case "pane-exited": case "pane-moved": case "terminals-lost": await refresh(); break;
      }
    }
  }
}

export async function discover(owner: AbortSignal, publish: Publish, state: (value: string) => void,
  env?: Parameters<typeof configuredHost>[0], supplied?: Awaited<ReturnType<typeof configuredHost>> | null) {
  const config = supplied === undefined ? await configuredHost(env).catch(() => null) : supplied;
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
      // Observe sockets need not carry machine events. Reconcile other clients'
      // receipts at the same passive cadence as membership, including on join.
      async function readSeen() {
        const response = await client.transport.fetch("/api/seen", { signal }).catch(() => null);
        if (!response?.ok) return [];
        const { finishes } = await response.json() as { finishes?: unknown };
        return Array.isArray(finishes) ? finishes.map(seenFinishBody).filter((f): f is SeenFinish => !!f) : [];
      }
      let seen = await readSeen();
      const streams = machines.filter(m => m.state === "connected").map(m => observe(client.machine(m.id), m.name, client.transport, signal, event => {
        publish(event);
        if (event.kind === "roster" && seen.length) publish({ kind: "seen", at: now(), finishes: seen });
      }));
      // Machine membership can change even when no pane stream is active.
      const membership = (async () => {
        const key = (list: typeof machines) => JSON.stringify(list.map(m => [m.id, m.name, m.state]));
        while (!signal.aborted) {
          await delay(5000, undefined, { signal });
          if (signal.aborted || key((await client.machines.list({ signal })).machines) !== key(machines)) break;
          const next = await readSeen();
          if (!signal.aborted && next.length && JSON.stringify(next) !== JSON.stringify(seen)) {
            publish({ kind: "seen", at: now(), finishes: next });
          }
          seen = next;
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
