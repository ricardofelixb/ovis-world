import { createHttpTransport, OvisChannel, type HttpTransportOptions } from "@ovis/sdk/core";
import { wsEventsPath } from "@ovis/protocol/machines";
import type { Send } from "../ipc/server";
import type { WorldModel } from "../model";

// Ovis allows 32 detached conversation watches per connection.
const MAX_WATCHES = 32;
const COALESCE_MS = 250;

export type ActivityKind = "changed" | "delta" | "reconnect";
export type WatchTarget = { machineId: string; paneId: string; key: string };

// Detached conversation interest so same-status progress reaches idle desks
// and active spoken replies. Event contents are never read or forwarded: only
// which agent changed. Hosts without "conversation-watch-detached" rely on
// roster status changes and fallback polling.
export function deskActivity(config: HttpTransportOptions, send: Send, owner: AbortSignal, world: () => WorldModel,
  onChanged?: (agentKey: string, kind: ActivityKind) => void,
  extraWatch?: () => WatchTarget | undefined) {
  const transport = createHttpTransport(config);
  const machines = new Map<string, ReturnType<typeof machineWatch>>();
  const changed = new Set<string>();
  let timer: ReturnType<typeof setTimeout> | undefined;

  function hint(key: string, kind: ActivityKind, emitPreview: boolean) {
    if (owner.aborted) return;
    onChanged?.(key, kind);
    if (!emitPreview) return;
    changed.add(key);
    timer ??= setTimeout(() => {
      timer = undefined;
      for (const agent_key of changed) send({ type: "desk.preview.changed", agent_key });
      changed.clear();
    }, COALESCE_MS);
  }

  function machineWatch(id: string) {
    let leads = new Map<string, string>();
    let extra: WatchTarget | undefined;
    let channel: OvisChannel | undefined, retry: ReturnType<typeof setTimeout> | undefined;
    let watched = new Set<string>(), supported = true, ready = false, opened = 0;
    function desired() {
      const map = new Map<string, { key: string; isLead: boolean }>();
      if (extra) map.set(extra.paneId, { key: extra.key, isLead: leads.has(extra.paneId) });
      for (const [pane, key] of leads) {
        if (map.has(pane)) continue;
        if (map.size >= MAX_WATCHES) break;
        map.set(pane, { key, isLead: true });
      }
      return map;
    }
    function apply() {
      if (!channel || !supported || !ready) return;
      const want = desired();
      for (const pane of watched) if (!want.has(pane)) {
        channel.send({ type: "conversation-watch", pane_id: pane, enabled: false, detached: true });
        watched.delete(pane);
      }
      for (const pane of want.keys()) if (!watched.has(pane)) {
        channel.send({ type: "conversation-watch", pane_id: pane, enabled: true, detached: true });
        watched.add(pane);
      }
    }
    function open() {
      retry = undefined;
      ready = false;
      let socket: OvisChannel;
      try { socket = channel = new OvisChannel(transport, wsEventsPath(id)); }
      catch {
        retry = setTimeout(open, 1000);
        return;
      }
      socket.subscribe({
        opened() { socket.setRole("observe"); },
        frame(f) {
          if (channel !== socket) return;
          if (!ready && (f.type === "features" || f.type === "snapshot") && f.features) {
            ready = true;
            supported = f.features.includes("conversation-watch-detached");
            if (!supported) return close();
            watched = new Set();
            apply();
            // Changes during a reconnect were not seen: hint each watched pane once.
            if (opened++) {
              const want = desired();
              for (const pane of watched) {
                const entry = want.get(pane);
                if (entry) hint(entry.key, "reconnect", entry.isLead);
              }
            }
          }
          if ((f.type === "conversation-changed" || f.type === "conversation-delta") && watched.has(f.pane_id)) {
            const entry = desired().get(f.pane_id);
            if (entry) hint(entry.key, f.type === "conversation-changed" ? "changed" : "delta", entry.isLead);
          }
        },
        closed() {
          if (socket !== channel) return;
          channel = undefined;
          ready = false;
          if (!owner.aborted && supported && (leads.size || extra)) retry = setTimeout(open, 1000);
        },
      });
    }
    function close() {
      clearTimeout(retry);
      retry = undefined;
      ready = false;
      const socket = channel;
      channel = undefined;
      socket?.dispose();
    }
    return {
      update(next: Map<string, string>, nextExtra?: WatchTarget) {
        leads = next;
        extra = nextExtra;
        if (!supported) return;
        if (!channel && !retry) open();
        else apply();
      },
      close,
    };
  }

  owner.addEventListener("abort", () => {
    clearTimeout(timer);
    for (const machine of machines.values()) machine.close();
    machines.clear();
  }, { once: true });

  // Call after every world change or speech-watch change. Same targets send nothing.
  return () => {
    if (owner.aborted) return;
    const { agents, machines: known } = world();
    const leads = new Map<string, Map<string, string>>();
    for (const agent of Object.values(agents)) {
      if (!agent.previewStamp || agent.refusal || agent.freshness !== "live" || agent.helper || agent.parentKey ||
          !agent.capabilities.reply_final || known[agent.machineId]?.state !== "connected") continue;
      let panes = leads.get(agent.machineId);
      if (!panes) leads.set(agent.machineId, panes = new Map());
      panes.set(agent.paneId, agent.key);
    }
    const target = extraWatch?.();
    const speechTarget = target && known[target.machineId]?.state === "connected" ? target : undefined;
    const activeIds = new Set(leads.keys());
    if (speechTarget) activeIds.add(speechTarget.machineId);
    for (const [id, machine] of machines) if (!activeIds.has(id)) {
      machine.close();
      machines.delete(id);
    }
    for (const id of activeIds) {
      let machine = machines.get(id);
      if (!machine) machines.set(id, machine = machineWatch(id));
      machine.update(leads.get(id) ?? new Map(), speechTarget?.machineId === id ? speechTarget : undefined);
    }
  };
}
