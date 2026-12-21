import { createHttpTransport, OvisChannel, type HttpTransportOptions } from "@ovis/sdk/core";
import { wsEventsPath } from "@ovis/protocol/machines";
import type { Send } from "../ipc/server";
import type { WorldModel } from "../model";

// Ovis allows 32 detached conversation watches per connection.
const MAX_WATCHES = 32;
const COALESCE_MS = 250;

// Detached conversation interest so same-status progress reaches idle desks.
// Event contents are never read or forwarded: only which lead changed.
// Hosts without "conversation-watch-detached" rely on roster status changes.
export function deskActivity(config: HttpTransportOptions, send: Send, owner: AbortSignal, world: () => WorldModel,
  onChanged?: (agentKey: string) => void) {
  const transport = createHttpTransport(config);
  const machines = new Map<string, ReturnType<typeof machineWatch>>();
  const changed = new Set<string>();
  let timer: ReturnType<typeof setTimeout> | undefined;

  function hint(key: string) {
    if (owner.aborted) return;
    onChanged?.(key);
    changed.add(key);
    timer ??= setTimeout(() => {
      timer = undefined;
      for (const agent_key of changed) send({ type: "desk.preview.changed", agent_key });
      changed.clear();
    }, COALESCE_MS);
  }

  function machineWatch(id: string) {
    let leads = new Map<string, string>();
    let channel: OvisChannel | undefined, retry: ReturnType<typeof setTimeout> | undefined;
    let watched = new Set<string>(), supported = true, opened = 0;
    function apply() {
      if (!channel || !supported) return;
      for (const pane of watched) if (!leads.has(pane)) {
        channel.send({ type: "conversation-watch", pane_id: pane, enabled: false, detached: true });
        watched.delete(pane);
      }
      for (const pane of leads.keys()) if (!watched.has(pane) && watched.size < MAX_WATCHES) {
        channel.send({ type: "conversation-watch", pane_id: pane, enabled: true, detached: true });
        watched.add(pane);
      }
    }
    function open() {
      retry = undefined;
      let socket: OvisChannel;
      try { socket = channel = new OvisChannel(transport, wsEventsPath(id)); }
      catch {
        retry = setTimeout(open, 1000);
        return;
      }
      let ready = false;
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
            // Changes during a reconnect were not seen: hint each lead once.
            if (opened++) for (const pane of watched) hint(leads.get(pane)!);
          }
          if ((f.type === "conversation-changed" || f.type === "conversation-delta") && watched.has(f.pane_id)) {
            const key = leads.get(f.pane_id);
            if (key) hint(key);
          }
        },
        closed() {
          if (socket !== channel) return;
          channel = undefined;
          if (!owner.aborted && supported && leads.size) retry = setTimeout(open, 1000);
        },
      });
    }
    function close() {
      clearTimeout(retry);
      retry = undefined;
      const socket = channel;
      channel = undefined;
      socket?.dispose();
    }
    return {
      update(next: Map<string, string>) {
        leads = next;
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

  // Call after every world change. Same leads send nothing.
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
    for (const [id, machine] of machines) if (!leads.has(id)) {
      machine.close();
      machines.delete(id);
    }
    for (const [id, panes] of leads) {
      let machine = machines.get(id);
      if (!machine) machines.set(id, machine = machineWatch(id));
      machine.update(panes);
    }
  };
}
