import { createHash } from "node:crypto";
import { sanitizeText } from "../model";

type Room = { id: string; space: string; name?: string; folder?: string };
export type RoomDocument = {
  spaces: ReadonlyMap<string, Room>;
  tabs: ReadonlyMap<string, Room>;
  terminals: ReadonlyMap<string, Room>;
};

const record = (value: unknown) => value !== null && typeof value === "object" && !Array.isArray(value)
  ? value as Record<string, unknown> : undefined;
const entries = (value: unknown): unknown[] => Array.isArray(value) ? value : [];
const idOf = (value: unknown) => typeof value === "string" && value.trim() ? value : undefined;
function displayName(value: unknown) {
  const name = sanitizeText(value, 64);
  // Match the separator guard in the Operations Board; paths aren't display names.
  return name && !/[/\\:=]/.test(name) ? name : undefined;
}

export const spaceWorkspaceId = (space: string) => `space:${space}`;
export const folderName = (path?: string) => displayName(path?.split(/[\\/]/).filter(Boolean).at(-1));

function indexTree(root: unknown, room: Room, terminals: Map<string, Room>) {
  // Documents are untrusted JSON; a deep tree must not exhaust the call stack.
  const pending = [root];
  while (pending.length) {
    const node = record(pending.pop());
    const id = idOf(record(node?.content)?.terminal);
    if (id && !terminals.has(id)) terminals.set(id, room);
    for (const child of entries(node?.children)) pending.push(child);
  }
}

export function readRooms(value: unknown): RoomDocument {
  const spaces = new Map<string, Room>(), tabs = new Map<string, Room>(), terminals = new Map<string, Room>();
  for (const valueOfSpace of entries(record(value)?.spaces)) {
    const space = record(valueOfSpace);
    const rawId = idOf(space?.id);
    if (!rawId || !Array.isArray(space?.tabs)) continue;
    const id = spaceWorkspaceId(rawId);
    if (spaces.has(id)) continue;
    const room = { id, space: rawId, name: displayName(space.name), folder: idOf(space.folder) };
    spaces.set(id, room);
    for (const valueOfTab of space.tabs as unknown[]) {
      const tab = record(valueOfTab);
      const tabId = idOf(tab?.id);
      if (tabId && !tabs.has(tabId)) tabs.set(tabId, room);
      indexTree(tab?.root, room, terminals);
    }
  }
  return { spaces, tabs, terminals };
}

export function roomOf({ address, labels, cwd }: { address: string; labels?: Readonly<Record<string, string>>; cwd: string },
  doc?: RoomDocument): { id: string; name?: string } {
  const space = idOf(labels?.["herdr.space"]);
  const tab = idOf(labels?.["herdr.tab"]);
  const id = space && spaceWorkspaceId(space);
  const room = doc?.terminals.get(address) ?? (id ? doc?.spaces.get(id) : tab ? doc?.tabs.get(tab) : undefined);
  const workspaceId = room?.id ?? id;
  const cwdName = folderName(cwd);
  if (workspaceId) return {
    id: workspaceId,
    name: room?.name ?? displayName(labels?.["ovis.workspace"]) ?? displayName(labels?.where?.split(" / ", 1)[0])
      ?? folderName(room?.folder) ?? cwdName ?? displayName(room?.space ?? space),
  };
  const hash = createHash("sha256").update(cwd).digest("hex").slice(0, 16);
  return { id: `folder-${hash}`, name: cwdName };
}
