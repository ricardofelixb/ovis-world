import type { DismissBackend } from "../ipc/dismiss";
import { emptyDirs, hireId, validPath, type HireBackend, type HireMachine, type HireResult } from "../ipc/hire";
import { sanitizeText, type WorldModel } from "../model";
import { agentKind, agents } from "./agents";
import { isLiveTerminal, isResting, type HcRoster, type Terminal } from "./roster";
import { folderName, roomOf, spaceWorkspaceId } from "./rooms";
import type { HcTerminals } from "./terminal";

const cd = `into() { case "$1" in -*) set -- "./$1";; esac; CDPATH= cd -P -- "$1"; }`;
const probe = `${cd}
if [ -n "$1" ]; then into "$1" || exit 1; printf '%s\\0' "$PWD"; fi
shift
for cmd do
  path=$(command -v "$cmd") || path=
  if [ ! -f "$path" ] || [ ! -x "$path" ]; then path=; fi
  printf '%s\\0' "$path"
done`;
// A bare name would let an hc template override the selected executable.
const executablePath = (path: unknown): path is string => validPath(path) && /^(?:[a-z]:)?\//i.test(path);
const MAX_DIRS = 500;
const list = `${cd}
into "\${1:-$HOME}" && [ -r . ] && [ -x . ] || exit 1
parent=\${PWD%/*}; [ "$PWD" = / ] || parent=\${parent:-/}
printf '%s\\0' "$PWD" "$parent" "$HOME"
n=0
for dir in ./* ./.[!.]* ./..?*; do
  [ -d "$dir" ] || continue
  printf '%s\\0' "\${dir#./}"
  n=$((n + 1)); [ "$n" -le ${MAX_DIRS} ] || break
done`;

type Exec = { code: number | null; stdout: string; timed_out: boolean; truncated: boolean };
type Room = { id: string; name: string; cwd?: string; space?: string };
const rejection = (error: unknown) => error as { kind?: string; rpcMessage?: string } | null;
const rejectedBeforeTarget = ["invalid_params", "machine_unknown", "needs_update", "unknown_method"];

function runFailed(error: unknown) {
  const { kind = "", rpcMessage } = rejection(error) ?? {};
  // hc 0.1.23 uses spawn_failed both for a refused spawn and for a lost holder reply.
  if (kind === "spawn_failed") return !!rpcMessage && rpcMessage !== "the holder did not answer";
  return rejectedBeforeTarget.includes(kind) || ["invalid_template", "config", "name_taken", "not_found"].includes(kind);
}

async function exec(scope: HcTerminals, on: string | undefined, script: string, args: string[], signal: AbortSignal) {
  const response = await scope.client.call<Exec>("machine.exec", { on, argv: ["sh", "-c", script, "sh", ...args], timeout: 8 }, signal);
  if (response.timed_out || response.truncated) return null;
  if (response.code !== 0) return [];
  return Buffer.from(response.stdout, "base64").toString("utf8").split("\0").slice(0, -1);
}

function rooms(roster: HcRoster, world: WorldModel, machineId: string): Room[] {
  const result = new Map<string, Room>();
  for (const space of roster.hireMachine(machineId)?.spaces?.values() ?? []) {
    if (hireId(space.id)) result.set(space.id, { id: space.id, name: space.name ?? folderName(space.folder) ?? "Room",
      cwd: space.folder, space: space.space });
  }
  const leads = Object.values(world.agents).filter(a => a.machineId === machineId && a.freshness === "live" && !a.parentKey && !a.helper)
    .sort((a, b) => a.paneId.localeCompare(b.paneId));
  for (const lead of leads) {
    const id = lead.workspaceId;
    if (!hireId(id) || result.get(id)?.cwd) continue;
    const terminal = roster.terminalFor(lead);
    if (!terminal || !validPath(terminal.cwd)) continue;
    const existing = result.get(id);
    const rawSpace = terminal.labels?.["herdr.space"];
    const space = rawSpace && spaceWorkspaceId(rawSpace) === id ? rawSpace : undefined;
    if (!existing && !space && roomOf({ ...terminal, labels: undefined }).id !== id) continue;
    result.set(id, { id, name: lead.workspaceLabel || "Room", space, ...existing, cwd: terminal.cwd });
  }
  return [...result.values()].filter(room => validPath(room.cwd));
}

export function hcHire(connection: () => HcTerminals | undefined, world: () => WorldModel): HireBackend & { dismiss: DismissBackend } {
  let catalogClient: HcTerminals["client"] | undefined;
  const connected = (scope: HcTerminals, id: string) => connection()?.client === scope.client && !world().needsSnapshot
    && world().machines[id]?.freshness === "live" && scope.roster.hireMachine(id);
  return {
    async catalog(signal) {
      const scope = connection();
      catalogClient = scope?.client;
      if (!scope) return { machines: [], error: "unavailable" };
      const results = await Promise.all(Object.keys(world().machines).filter(hireId).map(async id => {
        const machine = connected(scope, id);
        if (!machine) return null;
        try {
          const commands = await exec(scope, machine.on, probe, ["", ...agents.map(a => a.command)], signal);
          if (!commands?.length || !connected(scope, id)) return null;
          return {
            id, name: sanitizeText(machine.name, 64) || "Machine",
            workspaces: rooms(scope.roster, world(), id).map(({ id, name }) => ({ id, name })),
            agents: agents.filter((_, i) => executablePath(commands[i])).map(({ kind, label }) => ({ kind, label })),
          };
        } catch { return null; }
      }));
      const machines = results.filter((m): m is HireMachine => m !== null && m.agents.length > 0);
      return { machines };
    },
    async directories(signal, offered, { machine_id, path }) {
      const scope = connection();
      const machine = scope && scope.client === catalogClient && connected(scope, machine_id);
      if (!machine || !scope || !offered.some(m => m.id === machine_id)) return emptyDirs("unavailable");
      try {
        const entries = await exec(scope, machine.on, list, [path ?? ""], signal);
        if (!entries || !connected(scope, machine_id)) return emptyDirs("unavailable");
        const [currentPath, parent, home, ...names] = entries;
        if (!validPath(currentPath) || !validPath(parent, true) || !validPath(home, true)) return emptyDirs("not_found");
        const directories = names.filter(name => name.length <= 255 && validPath(name) && !/[/\\]/.test(name));
        return { path: currentPath, parent: parent || null, home, directories: directories.slice(0, MAX_DIRS), truncated: names.length > MAX_DIRS };
      } catch { return emptyDirs("unavailable"); }
    },
    async hire(signal, offered, request) {
      const { machine_id, kind, first_message } = request;
      const scope = connection();
      const machine = scope && scope.client === catalogClient && connected(scope, machine_id);
      const selection = offered.find(m => m.id === machine_id);
      const agent = agents.find(a => a.kind === kind);
      if (!scope || !machine || !agent || !selection?.agents.some(a => a.kind === kind)) return { status: "unavailable" };
      const id = "workspace_id" in request ? request.workspace_id : undefined;
      const currentRoom = () => rooms(scope.roster, world(), machine_id).find(r => r.id === id);
      const room = id === undefined ? undefined : currentRoom();
      if (id !== undefined && (!room?.cwd || !selection.workspaces.some(w => w.id === id))) return { status: "unavailable" };
      const folder = "cwd" in request ? request.cwd : room!.cwd!;
      const space = room?.space;
      let cwd: string, executable: string;
      try {
        // Recheck the selected directory and harness on that machine, just before launching.
        const checked = await exec(scope, machine.on, probe, [folder, agent.command], signal);
        if (!checked || !connected(scope, machine_id) || signal.aborted) return { status: "unavailable" };
        const [resolvedFolder, path] = checked;
        if (!validPath(resolvedFolder) || !executablePath(path)) return { status: "failed" };
        if (room) {
          const refreshed = currentRoom();
          if (refreshed?.cwd !== folder || refreshed.space !== space) return { status: "unavailable" };
        }
        cwd = room ? folder : resolvedFolder;
        executable = path;
      } catch { return { status: "unavailable" }; }

      const unknown: HireResult = { status: "unknown", ...(first_message && { message_state: "unknown" }) };
      let terminal: Terminal;
      try {
        terminal = await scope.client.call<Terminal>("terminal.run", {
          on: machine.on, argv: kind === "codex" ? [executable, "--no-daemon"] : [executable], cwd, no_parent: true,
          ...(space && { labels: { "herdr.space": space } }),
        }, AbortSignal.any([signal, AbortSignal.timeout(15_000)]));
      } catch (error) { return runFailed(error) ? { status: "failed" } : unknown; }
      const prefix = machine.on === undefined ? "" : `${machine.on}/`;
      const pane_id = terminal?.address?.slice(prefix.length);
      if (!terminal?.address?.startsWith(prefix) || !pane_id || !/^t[0-9a-z]+$/.test(pane_id) || terminal.reason === "spawn_pending") return unknown;
      if (!isLiveTerminal(terminal)) return { status: "failed" };
      const workspace_id = room?.id ?? roomOf({ address: terminal.address, cwd }).id;
      const result = { status: "started", machine_id, workspace_id, pane_id, kind } as const;
      if (!first_message?.trim()) return result;
      const target = { terminal: terminal.address };
      let ready: string;
      try {
        const wait = await scope.client.call<{ terminal: string; status: string; ended: boolean; reason: string }>("terminal.wait",
          { ...target, timeout: 60 }, AbortSignal.any([signal, AbortSignal.timeout(62_000)]));
        if (wait.terminal !== terminal.address || !wait.ended || wait.reason !== "status" || !["idle", "done"].includes(wait.status) ||
          !connected(scope, machine_id) || signal.aborted) return { ...result, message_state: "failed" };
        ready = wait.status;
      } catch { return { ...result, message_state: "failed" }; }
      try {
        // hc 0.1.23's conditional send does not accept the `done` status.
        const sent = await scope.client.call<{ turn: number }>("terminal.send",
          { ...target, text: first_message, ...(ready === "idle" && { if: ready }) }, signal);
        return { ...result, message_state: Number.isSafeInteger(sent?.turn) ? "sent" : "unknown" };
      } catch (error) {
        const kind = rejection(error)?.kind ?? "";
        const refused = rejectedBeforeTarget.includes(kind) || ["not_found", "blocked", "status_mismatch", "config"].includes(kind);
        return { ...result, message_state: refused ? "failed" : "unknown" };
      }
    },
    async dismiss(signal, agent, stillCurrent) {
      const scope = connection();
      const selected = scope?.roster.terminalFor(agent);
      if (!scope || !selected) return "unavailable";
      const params = { terminal: selected.address };
      const matches = (terminal?: Terminal) => terminal?.address === selected.address && terminal.created_ms === selected.created_ms;
      try {
        const current = await scope.client.call<Terminal>("terminal.get", params, signal);
        if (!matches(current) || !isLiveTerminal(current) || current.parent !== selected.parent ||
          (agent.resting ? !isResting(current) : agentKind(current) !== agent.agentKind) || signal.aborted ||
          !connected(scope, agent.machineId) || !matches(scope.roster.terminalFor(agent)) || !stillCurrent()) return "unavailable";
      } catch { return "unavailable"; }
      try {
        const killed = await scope.client.call<Terminal>("terminal.kill", params, signal);
        return killed && matches(killed) && killed.state === "finished" ? "closed" : "unknown";
      } catch (error) {
        const kind = rejection(error)?.kind ?? "";
        if (kind === "not_found" || kind === "finished") return "unavailable";
        return rejectedBeforeTarget.includes(kind) ? "failed" : "unknown";
      }
    },
  };
}
