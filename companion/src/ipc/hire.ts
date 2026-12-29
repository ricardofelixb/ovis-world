import type { Send } from "./server";

export type HireMachine = { id: string; name: string; workspaces: { id: string; name: string }[]; agents: { kind: string; label: string }[] };
export type Selection = { machine_id: string; workspace_id: string; kind: string; first_message?: string };
export type DirectoryQuery = { machine_id: string; path?: string };
export type WorkspaceSelection = { machine_id: string; cwd: string; kind: string; first_message?: string };
type DirectoryError = "denied" | "unavailable" | "not_found";
type DirectoryListing = { path: string; parent: string | null; home: string; directories: string[]; truncated: boolean; error?: DirectoryError };
type HireResult = { status: string; machine_id?: string; workspace_id?: string; pane_id?: string; kind?: string; message_state?: string };
export type HireBackend = {
  catalog(signal: AbortSignal): Promise<{ machines: HireMachine[]; error?: string }>;
  directories(signal: AbortSignal, offered: HireMachine[], request: DirectoryQuery): Promise<DirectoryListing>;
  hire(signal: AbortSignal, offered: HireMachine[], request: Selection | WorkspaceSelection): Promise<HireResult>;
};

export const hireId = (value: unknown): value is string => typeof value === "string" && /^[A-Za-z0-9_.:-]{1,128}$/.test(value);
export function validPath(value: unknown, allowEmpty = false): value is string {
  return typeof value === "string" && value.length <= 4096 && !/[\u0000-\u001f\u007f-\u009f]/u.test(value) && (allowEmpty || value.trim().length > 0);
}
const validMessage = (value: unknown) => value === undefined || (typeof value === "string" && value.length <= 20_000 &&
  value.trim() !== "" && !/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]/u.test(value));
export const validDirectory = ({ machine_id, path }: DirectoryQuery) => hireId(machine_id) && (path === undefined || validPath(path, true));
export const validSelection = (request: Selection | WorkspaceSelection) => hireId(request.machine_id) && hireId(request.kind)
  && ("workspace_id" in request ? hireId(request.workspace_id) : validPath(request.cwd))
  && validMessage(request.first_message);

export type HireRequest =
  | { type: "hire.options"; id: string }
  | ({ type: "hire.directories"; id: string } & DirectoryQuery)
  | ({ type: "hire.create"; id: string } & Selection)
  | ({ type: "hire.create_workspace"; id: string } & WorkspaceSelection);

const directoriesFields = new Set(["v", "type", "id", "machine_id", "path"]);
const createFields = new Set(["v", "type", "id", "machine_id", "workspace_id", "kind", "first_message"]);
const createWorkspaceFields = new Set(["v", "type", "id", "machine_id", "cwd", "kind", "first_message"]);
export const emptyDirs = (error: DirectoryError): DirectoryListing => ({ path: "", parent: null, home: "", directories: [], truncated: false, error });

export function hireDesk(backend: HireBackend | null, send: Send, owner: AbortSignal) {
  const seen = new Set<string>();
  let offered: HireMachine[] = [];
  let busy = false;
  let dirAbort: AbortController | null = null;

  return async (msg: HireRequest) => {
    const { id } = msg;
    if (!hireId(id) || owner.aborted || seen.has(id)) return;
    // Never evict a replay guard while its authenticated link is alive.
    const unavailable = !backend || busy || seen.size >= 4096;
    if (seen.size < 4096) seen.add(id);
    if (unavailable) {
      if (msg.type === "hire.options") send({ type: "hire.catalog", id, machines: [], error: "unavailable" });
      else if (msg.type === "hire.directories") send({ type: "hire.directory_list", id, ...emptyDirs("unavailable") });
      else send({ type: "hire.result", id, status: "unavailable" });
      return;
    }
    if (msg.type === "hire.directories") {
      dirAbort?.abort();
      const controller = new AbortController();
      dirAbort = controller;
      const signal = AbortSignal.any([owner, controller.signal, AbortSignal.timeout(10_000)]);
      try {
        const listing = validDirectory(msg) && Object.keys(msg).every(key => directoriesFields.has(key))
          ? await backend.directories(signal, offered, msg) : emptyDirs("denied");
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
        const catalog = Object.keys(msg).length === 3 ? await backend.catalog(signal)
          : { machines: [], error: "denied" };
        offered = catalog.machines;
        if (!owner.aborted) send({ type: "hire.catalog", id, ...catalog });
      } else {
        const fields = msg.type === "hire.create" ? createFields : createWorkspaceFields;
        const correctShape = msg.type === "hire.create" ? "workspace_id" in msg : "cwd" in msg;
        const result = correctShape && validSelection(msg) && Object.keys(msg).every(key => fields.has(key))
          ? await backend.hire(signal, previous, msg) : { status: "denied" };
        if (!owner.aborted) send({ type: "hire.result", id, ...result });
      }
    } finally {
      busy = false;
    }
  };
}
