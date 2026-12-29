import { createHash } from "node:crypto";
import { sanitizeText } from "../model";

type Room = { id: string; space: string; name?: string; folder?: string };
export type RoomDocument = {
  spaces: ReadonlyMap<string, Room>;
  tabs: ReadonlyMap<string, Room>;
  terminals: ReadonlyMap<string, Room>;
  paneNames: ReadonlyMap<string, string>;
  tabNames: ReadonlyMap<string, string>;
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

function indexTree(root: unknown, room: Room, terminals: Map<string, Room>, paneNames: Map<string, string>, tabName?: string) {
  // Documents are untrusted JSON; a deep tree must not exhaust the call stack.
  const pending = [root];
  let count = 0, singlePane: string | undefined;
  while (pending.length) {
    const node = record(pending.pop());
    const id = idOf(record(node?.content)?.terminal);
    if (id) {
      count++;
      if (!terminals.has(id)) {
        terminals.set(id, room);
        const name = displayName(node?.title);
        if (name) paneNames.set(id, name);
        else singlePane = id;
      }
    }
    for (const child of entries(node?.children)) pending.push(child);
  }
  if (count === 1 && singlePane && tabName) paneNames.set(singlePane, tabName);
}

export function readRooms(value: unknown): RoomDocument {
  const spaces = new Map<string, Room>(), tabs = new Map<string, Room>(), terminals = new Map<string, Room>();
  const paneNames = new Map<string, string>(), tabNames = new Map<string, string>();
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
      const name = displayName(tab?.name);
      if (tabId && !tabs.has(tabId)) {
        tabs.set(tabId, room);
        if (name) tabNames.set(tabId, name);
      }
      indexTree(tab?.root, room, terminals, paneNames, name);
    }
  }
  return { spaces, tabs, terminals, paneNames, tabNames };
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
