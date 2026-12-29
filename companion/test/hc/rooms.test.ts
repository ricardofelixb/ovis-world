import { expect, test } from "bun:test";
import { readRooms, roomOf } from "../../src/hc/rooms";

const pane = (terminal: string) => ({ type: "block", content: { terminal } });
const terminal = (address: string, labels?: Record<string, string>) => ({
  address, cwd: "/private/projects/orchard", labels,
});
const doc = { spaces: [
  { id: "garden", name: "Garden", tabs: [{ id: "tab-1", root: { type: "row", children: [
    pane("t7"), { type: "stack", children: [pane("t8")] },
  ] } }] },
  { id: "library", name: "Library", tabs: [] },
] };

test("document placement of nested panes wins over stale space and tab labels", () => {
  const rooms = readRooms(doc);
  for (const address of ["t7", "t8"]) {
    expect(roomOf(terminal(address, { "herdr.space": "library" }), rooms)).toEqual({ id: "space:garden", name: "Garden" });
  }
});

test("space labels win over tab labels, and a known tab supplies its space", () => {
  const rooms = readRooms(doc);
  expect(roomOf(terminal("t9", { "herdr.space": "library", "herdr.tab": "tab-1" }), rooms))
    .toEqual({ id: "space:library", name: "Library" });
  expect(roomOf(terminal("t9", { "herdr.tab": "tab-1" }), rooms)).toEqual({ id: "space:garden", name: "Garden" });
  expect(roomOf(terminal("t9", { "herdr.space": "shed", where: "\x1b[31mShed\x1b[0m / logs" }), rooms))
    .toEqual({ id: "space:shed", name: "Shed" });
  expect(roomOf(terminal("t9", { "herdr.space": "shed" }), rooms)).toEqual({ id: "space:shed", name: "orchard" });
});

test("uses the first safe workspace name without exposing raw paths or conflating names with IDs", () => {
  const rooms = readRooms({ spaces: [
    { id: "named", name: "  Garden  ", folder: "/projects/folder", tabs: [] },
    { id: "blank", name: "", folder: "C:\\projects\\folder\\", tabs: [] },
  ] });
  const labels = { "ovis.workspace": "From label", where: "From where / tab" };
  expect(roomOf(terminal("t7", { ...labels, "herdr.space": "named" }), rooms))
    .toEqual({ id: "space:named", name: "Garden" });
  expect(roomOf(terminal("t7", { ...labels, "herdr.space": "blank" }), rooms))
    .toEqual({ id: "space:blank", name: "From label" });
  expect(roomOf(terminal("t7", { ...labels, "herdr.space": "blank", "ovis.workspace": "/private/path" }), rooms))
    .toEqual({ id: "space:blank", name: "From where" });
  expect(roomOf(terminal("t7", { "herdr.space": "blank" }), rooms))
    .toEqual({ id: "space:blank", name: "folder" });
  expect(roomOf(terminal("t7", { "herdr.space": "my-proj" })))
    .toEqual({ id: "space:my-proj", name: "orchard" });
  expect(roomOf({ address: "t7", cwd: "", labels: { "herdr.space": "my-proj" } }))
    .toEqual({ id: "space:my-proj", name: "my-proj" });
});

test("ignores unknown shapes and unknown tabs, and hashes the start folder instead of the foreground cwd", () => {
  const opened = { ...terminal("t9", { "herdr.tab": "missing" }), foreground: { cwd: "/other/proj" } };
  const folder = { id: "folder-38c42aa5fe122381", name: "orchard" };
  expect(roomOf(opened, readRooms({ spaces: { garden: {} } }))).toEqual(folder);
  expect(roomOf(terminal("t10"), readRooms({ spaces: [null, { id: 3, tabs: [] }, { id: "garden", tabs: [false] }] })))
    .toEqual(folder);
  expect(roomOf(opened, readRooms(doc))).toEqual(folder);
});

test("workspace labels name a folder-backed room without changing its ID", () => {
  const id = "folder-38c42aa5fe122381";
  expect(roomOf(terminal("t7", { "ovis.workspace": "Orchard Bench", where: "Other / tab" })))
    .toEqual({ id, name: "Orchard Bench" });
  expect(roomOf(terminal("t7", { "ovis.workspace": id, where: "Orchard Bench / tab" })))
    .toEqual({ id, name: "Orchard Bench" });
});

test("document addresses are local to the machine, not aliases for other machines", () => {
  const rooms = readRooms({ spaces: [{ id: "garden", name: "Garden", tabs: [{ root: pane("other/t7") }] }] });
  expect(roomOf(terminal("t7"), rooms).id).toBe("folder-38c42aa5fe122381");
});
