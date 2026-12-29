import { setTimeout as delay } from "node:timers/promises";
import { StringDecoder } from "node:string_decoder";
import { connectHc, type HcTarget } from "./client";
import { HcRoster, type Machine, type Publish, type TerminalEvent, type TerminalSnapshot } from "./roster";
import { readRooms } from "./rooms";
import type { HcTerminals } from "./terminal";

type Client = Awaited<ReturnType<typeof connectHc>>;
type Notice = { method: "event"; params: TerminalEvent } | { method: "missed"; params: TerminalSnapshot };
const MAX_LINE = 16 * 1024 * 1024;
const HERDR_APP = "herdr-app";

async function observe(client: Client, roster: HcRoster, signal: AbortSignal, connected: () => void,
  activate: () => void, onChange?: () => void) {
  const decoder = new StringDecoder("utf8");
  let tail = "";
  let pending: Notice[] = [];
  let ready = false, draining = false;
  const machines = async () => (await client.call<{ machines: Machine[] }>("machine.list", {},
    AbortSignal.any([signal, AbortSignal.timeout(5000)]))).machines;
  let requested = 0, applied = 0;
  const openingDocuments = new Map<string | undefined, ReturnType<typeof readDocument>>();
  async function refreshMachines(publish = true) {
    const revision = ++requested;
    const current = await machines();
    // A scheduled poll must not overwrite a newer read made for a removal or missed snapshot.
    if (signal.aborted || revision < applied) return;
    applied = revision;
    if (publish) {
      const names = connectedNames(current).filter(on => !roster.hasConnectedMachine(on));
      const documents = names.length ? await readDocuments(names, readOpeningDocument) : undefined;
      if (signal.aborted || revision < applied) return;
      roster.updateMachines(current, documents);
    }
    return current;
  }

  async function readDocument(on?: string) {
    try {
      const result = await client.call<{ value: unknown }>("doc.get", { name: HERDR_APP, ...(on !== undefined && { on }) },
        AbortSignal.any([signal, AbortSignal.timeout(1000)]));
      return readRooms(result?.value);
    } catch { return readRooms(undefined); }
  }

  function readOpeningDocument(on?: string) {
    const pending = openingDocuments.get(on);
    if (pending) return pending;
    const read = readDocument(on).finally(() => openingDocuments.delete(on));
    openingDocuments.set(on, read);
    return read;
  }

  const connectedNames = (current: Machine[]) => current.filter(m => m.state === "connected").map(m => m.name);
  async function readDocuments(names: (string | undefined)[], read = readDocument) {
    return new Map(await Promise.all([...new Set(names)].map(async on => [on, await read(on)] as const)));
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
          if (method === "missed") {
            if (!roster.canReplace(params.seq)) continue;
            const current = await refreshMachines(false);
            if (!current) continue;
            const documents = await readDocuments([undefined, ...connectedNames(current)]);
            if (!signal.aborted) {
              roster.missed(params, current, documents);
              onChange?.();
            }
          } else if (roster.isNew(params.seq)) {
            if (params.type === "doc") {
              roster.apply(params);
              const data = params.data as { name?: unknown; machine?: unknown } | null;
              const on = data?.machine;
              if (data?.name !== HERDR_APP || (on !== undefined && typeof on !== "string") || !roster.hasConnectedMachine(on)) continue;
              const document = await readDocument(on);
              if (!signal.aborted) {
                roster.updateDocument(on, document);
                onChange?.();
              }
              continue;
            }
            // hc also sends removed when a remote line loses its roster. Read
            // the line state before treating a removal as a program exit.
            if (params.type === "removed" && params.terminal?.includes("/")) {
              await refreshMachines();
            }
            if (!signal.aborted) {
              roster.apply(params);
              // Raw status can change without changing the projected desk row.
              onChange?.();
            }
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
  const documents = await readDocuments([undefined, ...connectedNames(current)]);
  signal.throwIfAborted();
  activate();
  roster.start(initial, current, documents);
  connected();
  ready = true;
  void drain();
  while (!signal.aborted) {
    await delay(5000, undefined, { signal });
    if (!draining) await refreshMachines();
  }
}

export async function discoverHc(target: () => HcTarget, owner: AbortSignal, publish: Publish, state: (value: string) => void,
  terminals?: (connection?: HcTerminals) => void, onChange?: () => void) {
  let joined = false;
  let previous: { key: string; roster: HcRoster } | undefined;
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
      const key = JSON.stringify([endpoint, client.core]);
      if (previous?.key !== key) {
        previous = { key, roster: new HcRoster(id, endpoint.kind === "ssh" ? endpoint.host : client.core.name, publish) };
      }
      const connection = { client, roster: previous.roster };
      await observe(client, connection.roster, signal, () => {
        joined = online = true;
        state("connected");
      }, () => terminals?.(connection), onChange);
    } catch {
      // Errors can carry endpoint paths, terminal contents or remote output.
      // Only publish the generic state, never the error itself.
    } finally {
      terminals?.();
      scope.abort();
      client?.close();
    }
    if (owner.aborted) break;
    if (online) publish({ kind: "drop", at: Math.floor(performance.now()) });
    state(joined ? "reconnecting" : "herdr-core not found");
    await delay(2000, undefined, { signal: owner }).catch(() => {});
  }
}
