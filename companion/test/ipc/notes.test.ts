import { expect, test } from "bun:test";
import { notebook } from "../../src/ovis/extensions/notes";

test("browse titles only, read whole Markdown and protect intervening edits on save", async () => {
  const path = "Garden/Water & soil.md";
  let text = "# Garden\n";
  let writes = 0;
  let watching = false;
  const server = Bun.serve({ hostname: "127.0.0.1", port: 0, async fetch(req) {
    const url = new URL(req.url);
    if (url.pathname === "/api/fork/notes") return Response.json({ notes: [
      { path, text: "private snippet" }, { path: "First.md" }, { path: "../other.md" }, { path: ".hidden.md" },
    ] });
    if (url.pathname !== "/api/fork/notes/file" || url.searchParams.get("path") !== path) return new Response(null, { status: 404 });
    if (req.method === "PUT") {
      if (watching) return new Response(null, { status: 403 });
      writes++;
      text = (await req.json() as {text: string}).text;
    }
    return Response.json({ path, text });
  } });
  try {
    const frames: Record<string, unknown>[] = [];
    const notes = notebook({ url: server.url.href }, frame => frames.push(frame), new AbortController().signal);
    await notes({ type: "notes.list", id: "1" });
    expect(frames.pop()).toEqual({ type: "notes.result", id: "1", paths: [path, "First.md"] });
    await notes({ type: "notes.read", id: "2", path });
    const first = frames.pop()!;
    expect(first.text).toBe(text);
    expect(first.revision).toMatch(/^[a-f0-9]{64}$/);
    const save = { type: "notes.save", id: "3", path, revision: String(first.revision), text: "New" } as const;
    await notes(save);
    const saved = frames.pop()!;
    expect(text).toBe("New");
    expect(saved.revision).not.toBe(first.revision);
    text = "Changed in Ovis";
    await notes({ ...save, id: "4", revision: String(saved.revision) });
    expect(frames.pop()).toMatchObject({ error: "changed" });
    expect(writes).toBe(1);
    expect(text).toBe("Changed in Ovis");
    watching = true;
    text = "# Garden\n";
    await notes({ ...save, id: "5" });
    expect(frames.pop()).toMatchObject({ error: "denied" });
    expect(writes).toBe(1);
  } finally {
    server.stop(true);
  }
});
