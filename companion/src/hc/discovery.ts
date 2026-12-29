import { setTimeout as delay } from "node:timers/promises";
import { StringDecoder } from "node:string_decoder";
import { connectHc, type HcTarget } from "./client";
import { HcRoster, type Machine, type Publish, type TerminalEvent, type TerminalSnapshot } from "./roster";

type Client = Awaited<ReturnType<typeof connectHc>>;
type Notice = { method: "event"; params: TerminalEvent } | { method: "missed"; params: TerminalSnapshot };
const MAX_LINE = 16 * 1024 * 1024;

async function observe(client: Client, roster: HcRoster, signal: AbortSignal, connected: () => void) {
  const decoder = new StringDecoder("utf8");
  let tail = "";
  let pending: Notice[] = [];
  let ready = false, draining = false;
  const machines = async () => (await client.call<{ machines: Machine[] }>("machine.list", {},
    AbortSignal.any([signal, AbortSignal.timeout(5000)]))).machines;
  let requested = 0, applied = 0;
  async function refreshMachines() {
    const revision = ++requested;
    const current = await machines();
    // A scheduled poll must not overwrite a newer read made for a removal.
    if (signal.aborted || revision < applied) return;
    applied = revision;
    roster.updateMachines(current);
  }

  async function drain() {
    if (!ready || draining) return;
    draining = true;
    try {
      while (pending.length && !signal.aborted) {
        const batch = pending;
        pending = [];
        for (const { method, params } of batch) {
          if (signal.aborted) return;
          if (method === "missed") roster.missed(params);
          else if (roster.isNew(params.seq)) {
            // hc also sends removed when a remote line loses its roster. Read
            // the line state before treating a removal as a program exit.
            if (params.type === "removed" && params.terminal?.includes("/")) {
              await refreshMachines();
            }
            if (!signal.aborted) roster.apply(params);
          }
        }
      }
    } catch { client.close(); }
    finally { draining = false; }
  }

  const initial = await client.stream<TerminalSnapshot & { channel: number }>("events.subscribe", {}, {
    data(bytes) {
      const lines = (tail + decoder.write(bytes)).split("\n");
      tail = lines.pop()!;
      if (tail.length > MAX_LINE) throw new Error("hc notification too large");
      for (const line of lines) {
        if (!line.trim()) continue;
        if (line.length > MAX_LINE) throw new Error("hc notification too large");
        const message = JSON.parse(line);
        if (message.method !== "event" && message.method !== "missed") continue;
        if (!Number.isSafeInteger(message.params?.seq)) throw new Error("Invalid hc notification");
        if (pending.length >= 10000) throw new Error("hc subscription backlog too large");
        pending.push(message);
      }
      void drain();
    },
    close: client.close,
  });
  const current = await machines();
  signal.throwIfAborted();
  roster.start(initial, current);
  connected();
  ready = true;
  void drain();
  while (!signal.aborted) {
    await delay(5000, undefined, { signal });
    await refreshMachines();
  }
}

export async function discoverHc(target: () => HcTarget, owner: AbortSignal, publish: Publish, state: (value: string) => void) {
  let joined = false;
  while (!owner.aborted) {
    const scope = new AbortController();
    const signal = AbortSignal.any([owner, scope.signal]);
    let client: Client | undefined;
    let online = false;
    try {
      const endpoint = target();
      client = await connectHc(endpoint, signal);
      void client.closed.then(() => scope.abort());
      const id = endpoint.kind === "ssh" ? endpoint.host : "local";
      const roster = new HcRoster(id, endpoint.kind === "ssh" ? endpoint.host : client.core.name, publish);
      await observe(client, roster, signal, () => {
        joined = online = true;
        state("connected");
      });
    } catch {
      // Errors can carry endpoint paths, terminal contents or remote output.
      // Only publish the generic state, never the error itself.
    } finally {
      scope.abort();
      client?.close();
    }
    if (owner.aborted) break;
    if (online) publish({ kind: "drop", at: Math.floor(performance.now()) });
    state(joined ? "reconnecting" : "herdr-core not found");
    await delay(2000, undefined, { signal: owner }).catch(() => {});
  }
}
