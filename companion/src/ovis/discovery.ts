import { setTimeout as delay } from "node:timers/promises";
import { MAX_LABEL_CHARS } from "@ovis/protocol/labels";
import { sameAgentSession } from "@ovis/protocol/live-session";
import { paneWindowName } from "@ovis/protocol/notify-policy";
import { createOvisClient, isOvisError, type MachineClient } from "@ovis/sdk/index";
import { readSeen } from "./seen";
import { canDrive } from "./send";
import { readSnapshot, type OvisTransport } from "@ovis/sdk/transport";
import { statusTime, type MachineRoster, type OvisEvent } from "../model";
import { configuredHost } from "./connect";
import type { SessionSnapshot } from "./protocol";

type Publish = (event: OvisEvent) => void;
const now = () => Math.floor(performance.now());

function displayName(label: unknown, ids: (string | undefined)[], forbidden = /[/\\:=]/) {
  if (typeof label !== "string") return;
  const name = Bun.stripANSI(label).replace(/\p{Cf}/gu, "").replace(/[\s\p{Cc}]+/gu, " ").trim();
  // The protocol limit counts UTF-16 units. Drop a surrogate cut by the slice.
  const bounded = name.slice(0, MAX_LABEL_CHARS).replace(/\p{Cs}/gu, "").trimEnd();
  if (bounded && !ids.includes(bounded) && !ids.includes(name) && !forbidden.test(name)) return bounded;
}

function paneDisplayName(pane: SessionSnapshot["panes"][number], { panes, tabs }: SessionSnapshot, ids: (string | undefined)[]) {
  if (pane.label?.trim()) return displayName(pane.label, ids);
  const inTab = (item: { workspace_id: string; tab_id: string }) =>
    item.workspace_id === pane.workspace_id && item.tab_id === pane.tab_id;
  const tab = tabs.find(inTab);
  if (tab?.pane_count !== 1 || panes.some(p => p !== pane && inTab(p))) return;
  // Check the full label before Ovis shortens it, including paths beyond the cutoff.
  const label = displayName(tab.label, ids);
  if (!label || /^\d+$/.test(label)) return;
  return displayName(paneWindowName(pane, tabs), ids);
}

function workspaceName({ label, number, workspace_id }: SessionSnapshot["workspaces"][number]) {
  return displayName(label, [workspace_id], /[/\\]/) ?? (Number.isSafeInteger(number) && number > 0 ? `Workspace ${number}` : undefined);
}

async function observe(pc: MachineClient, name: string, transport: OvisTransport, signal: AbortSignal, publish: Publish) {
  const id = pc.id;
  async function refresh(snapshot?: SessionSnapshot) {
    const [sessions, current, drive] = await Promise.all([
      pc.sessions.list({ signal }), snapshot ?? readSnapshot(transport, id, { passive: true, signal }),
      canDrive(transport, signal).catch(() => false),
    ]);
    const workspaces = new Map(current.workspaces.map(w => [w.workspace_id, w]));
    const matches = sessions.map(row => {
      const pane = current.panes.find(p => p.pane_id === row.paneId && p.terminal_id === row.terminalId);
      // The two reads may straddle a move. Don't borrow a name from either side.
      const workspace = pane?.workspace_id === row.workspaceId && [id, row.workspaceId, row.paneId, row.terminalId].every(value => value?.trim()) &&
        workspaces.get(row.workspaceId);
      const needsPassive = snapshot && workspace && pane?.agent_session && !row.session &&
        pane.tab_id === row.tabId && pane.agent?.trim() === row.agent;
      return { row, pane, workspace, needsPassive };
    });
    // The socket can include a session the passive roster omits. Never use that
    // socket occupant's name. Check all such rows against one fresh passive read.
    const fresh = matches.some(m => m.needsPassive) ? await readSnapshot(transport, id, { passive: true, signal }) : undefined;
    const rows = matches.map(({ row, pane, workspace, needsPassive }) => {
      const metadata = needsPassive ? fresh : current;
      const source = needsPassive ? metadata?.panes.find(p => p.pane_id === row.paneId && p.terminal_id === row.terminalId &&
        p.workspace_id === row.workspaceId && p.agent?.trim() === row.agent) : pane;
      const room = needsPassive ? source && metadata?.workspaces.find(w => w.workspace_id === row.workspaceId) : workspace;
      const workspaceLabel = room && workspaceName(room);
      const ids = [id, row.workspaceId, row.paneId, row.terminalId, row.tabId];
      const paneName = room && metadata && source && row.tabId?.trim() && source.tab_id === row.tabId &&
        (!source.agent?.trim() || source.agent.trim() === row.agent) && sameAgentSession(source.agent_session, row.session) &&
        paneDisplayName(source, metadata, [...ids, row.session?.value, row.session?.selection, pane?.agent_session?.value,
          pane?.agent_session?.selection, row.target?.binding]);
      return { ...row, target: pane ? row.target : null, displayLabel: paneName || row.label, parent_pane_id: pane?.parent_pane_id,
        ...(paneName && { paneName }),
        ...(workspaceLabel && { workspaceLabel }),
        changed_at: statusTime(row.status, pane),
        finish_id: pane?.finish_id, finish_epoch: current.finish_epoch };
    });
    if (!signal.aborted) publish({ kind: "roster", at: now(), machine: { id, name, state: "connected", rows, drive } });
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
      // Observe sockets need not carry machine events. Reconcile other clients'
      // receipts at the same passive cadence as membership, including on join.
      let seen = await readSeen(client.transport, signal);
      // Keep the dim last-known board until the first populated roster. Don't
      // block healthy machines on a slow peer, or wait forever on an empty hub.
      const connected = machines.filter(m => m.state === "connected");
      // Even a rowless roster carries the drive decision for that machine.
      const received = new Map<string, MachineRoster>();
      let joined = false;
      function join() {
        const initial = machines.map(({ id, name, state }) => received.get(id) ?? { id, name, state, rows: [] });
        received.clear();
        publish({ kind: "snapshot", at: now(), machines: initial, finishes: seen });
        joined = true;
        state("connected");
      }
      if (!connected.length) join();
      const streams = connected.map(m => observe(client.machine(m.id), m.name, client.transport, signal, event => {
        if (!joined && event.kind === "roster") {
          received.set(m.id, event.machine);
          if (event.machine.rows.length || received.size === connected.length) join();
          return;
        }
        publish(event.kind === "roster" ? { ...event, finishes: seen } : event);
      }));
      // Machine membership can change even when no pane stream is active.
      const membership = (async () => {
        const key = (list: typeof machines) => JSON.stringify(list.map(m => [m.id, m.name, m.state]));
        while (!signal.aborted) {
          await delay(5000, undefined, { signal });
          if (signal.aborted || key((await client.machines.list({ signal })).machines) !== key(machines)) break;
          const next = await readSeen(client.transport, signal);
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
