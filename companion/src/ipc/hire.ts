import type { WorldModel } from "../model";
import { createHttpTransport, type HttpTransportOptions } from "../ovis/sdk";
import {
  createHire, createWorkspaceHire, hireCatalog, hireDirectories, hireId,
  type DirectoryQuery, type HireMachine, type Selection, type WorkspaceSelection,
} from "../ovis/hire";
import type { Send } from "./server";

export type HireRequest =
  | { type: "hire.options"; id: string }
  | ({ type: "hire.directories"; id: string } & DirectoryQuery)
  | ({ type: "hire.create"; id: string } & Selection)
  | ({ type: "hire.create_workspace"; id: string } & WorkspaceSelection);

const directoriesFields = new Set(["v", "type", "id", "machine_id", "path"]);
const createFields = new Set(["v", "type", "id", "machine_id", "workspace_id", "kind", "first_message"]);
const createWorkspaceFields = new Set(["v", "type", "id", "machine_id", "cwd", "label", "kind", "first_message"]);
const EMPTY_DIRS = { path: "", parent: null, home: "", directories: [], truncated: false };

export function hireDesk(config: HttpTransportOptions | null, send: Send, owner: AbortSignal, world: () => WorldModel) {
  const transport = config && createHttpTransport(config);
  const seen = new Set<string>();
  let offered: HireMachine[] = [];
  let busy = false;
  let dirAbort: AbortController | null = null;

  return async (msg: HireRequest) => {
    const { id } = msg;
    if (!hireId(id) || owner.aborted || seen.has(id)) return;
    // Never evict a replay guard while its authenticated link is alive.
    const unavailable = !transport || busy || seen.size >= 4096;
    if (seen.size < 4096) seen.add(id);
    if (unavailable) {
      if (msg.type === "hire.options") send({ type: "hire.catalog", id, machines: [], error: "unavailable" });
      else if (msg.type === "hire.directories") send({ type: "hire.directory_list", id, ...EMPTY_DIRS, error: "unavailable" });
      else send({ type: "hire.result", id, status: "unavailable" });
      return;
    }
    if (msg.type === "hire.directories") {
      dirAbort?.abort();
      const controller = new AbortController();
      dirAbort = controller;
      const signal = AbortSignal.any([owner, controller.signal, AbortSignal.timeout(10_000)]);
      try {
        const listing = Object.keys(msg).every(key => directoriesFields.has(key))
          ? await hireDirectories(transport, world, signal, offered, msg)
          : { ...EMPTY_DIRS, error: "denied" as const };
        if (!owner.aborted && !controller.signal.aborted) send({ type: "hire.directory_list", id, ...listing });
      } finally {
        if (dirAbort === controller) dirAbort = null;
      }
      return;
    }
    dirAbort?.abort();
    dirAbort = null;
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
      } else if (msg.type === "hire.create") {
        const result = Object.keys(msg).every(key => createFields.has(key))
          ? await createHire(transport, world, signal, previous, msg) : { status: "denied" };
        if (!owner.aborted) send({ type: "hire.result", id, ...result });
      } else {
        const result = Object.keys(msg).every(key => createWorkspaceFields.has(key))
          ? await createWorkspaceHire(transport, world, signal, previous, msg) : { status: "denied" };
        if (!owner.aborted) send({ type: "hire.result", id, ...result });
      }
    } finally {
      busy = false;
    }
  };
}
