import { createHttpTransport, type HttpTransportOptions } from "@ovis/sdk/core";
import type { Send } from "../../ipc/server";
import { hireId } from "../hire";

export type NotesRequest = { type: "notes.list"; id: string }
  | { type: "notes.read"; id: string; path: string }
  | { type: "notes.save"; id: string; path: string; revision: string; text: string };

const ROOT = "/api/fork/notes";
const revision = (text: string) => new Bun.CryptoHasher("sha256").update(text).digest("hex");
function valid(path: unknown): path is string {
  if (typeof path !== "string" || path.length > 1024 || !/\.md$/i.test(path) || /[\\\p{Cc}]/u.test(path)) return false;
  const parts = path.split("/");
  return parts.length <= 4 && parts.every(part => part && !part.startsWith(".") && part === part.trim());
}

// Notes belong to the configured host, even when visiting another machine's floor.
export function notebook(config: HttpTransportOptions | null, send: Send, owner: AbortSignal) {
  const host = config && createHttpTransport(config);
  let paths = new Set<string>();
  return async (msg: NotesRequest) => {
    if (owner.aborted || !hireId(msg.id)) return;
    const reply = (fields: object) => {
      if (!owner.aborted) send({ type: "notes.result", id: msg.id, ...fields });
    };
    if (!host) return reply({ error: "unavailable" });
    const signal = AbortSignal.any([owner, AbortSignal.timeout(15_000)]);
    try {
      if (msg.type === "notes.list") {
        const res = await host.fetch(ROOT, { signal });
        if (!res.ok) return reply({ error: "unavailable" });
        const { notes } = await res.json() as { notes: { path: unknown }[] };
        if (!Array.isArray(notes)) return reply({ error: "unavailable" });
        // Drop search snippets. Only an explicitly opened note crosses IPC.
        paths = new Set(notes.slice(0, 500).map(row => row?.path).filter(valid));
        return reply({ paths: [...paths] });
      }
      if (!paths.has(msg.path)) return reply({ error: "missing" });
      const url = ROOT + "/file?" + new URLSearchParams({ path: msg.path });
      const res = await host.fetch(url, { signal });
      if (!res.ok) return reply({ error: res.status === 404 ? "missing" : "unavailable" });
      const file = await res.json() as { path: unknown; text: unknown };
      if (file.path !== msg.path || typeof file.text !== "string") return reply({ error: "unavailable" });
      if (file.text.length > 1_000_000) return reply({ error: "large" });
      const current = revision(file.text);
      if (msg.type === "notes.read") return reply({ text: file.text, revision: current });
      // The host has no conditional PUT. Re-read immediately before replacing the text.
      if (msg.revision !== current) return reply({ error: "changed" });
      if (typeof msg.text !== "string" || msg.text.length > 1_000_000) return reply({ error: "large" });
      const saved = await host.fetch(url, { signal, method: "PUT", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ text: msg.text }) });
      if (!saved.ok) return reply({ error: saved.status === 403 ? "denied" : "unavailable" });
      const result = await saved.json() as { path: unknown; text: unknown };
      if (result.path !== msg.path || result.text !== msg.text) return reply({ error: "changed" });
      return reply({ revision: revision(msg.text) });
    } catch {
      reply({ error: "unavailable" });
    }
  };
}
