import type { Send } from "../ipc/server";
import { sanitizeText, type WorldModel } from "../model";
import type { FileKind } from "./protocol";
import { ApiError, createHostClient, createHttpTransport, createNativeClient, fromHttpError, isOvisError,
  type HttpTransportOptions } from "./sdk";

export type FileRequest = { type: "file.open"; stream_id: number; agent_key: string; path: string }
  | { type: "file.read" | "file.close"; stream_id: number };
type FileError = "not_found" | "denied" | "too_large" | "offline" | "timeout" | "failed";
const MAX_CANDIDATES = 10;

/** One packet, and half of what the link holds before it drops. */
export const MAX_FILE_BYTES = 4 * 1024 * 1024;
const STEP_TIMEOUT_MS = 20_000;
const MAX_PATH_LENGTH = 2048;
const PATH_RE = /^(?:\/(?!\/)|~\/|[A-Za-z]:[\\/])[^\u0000-\u001f\u007f-\u009f]+$/;
// Against the pane's folder. The host refuses any `..` segment.
const RELATIVE_RE = /^(?![~/])(?!.*(?:^|\/)\.\.(?:\/|$))[^:\\\u0000-\u001f\u007f-\u009f]+$/;
const FORMAT = 5;
const kinds: FileKind[] = ["image", "video", "audio", "pdf", "text", "binary"];
const openFields = new Set(["v", "type", "stream_id", "agent_key", "path"]);

/** A path from the root, the home folder or a Windows drive. A network share is none of these. */
export const isAbsolutePath = (path: unknown): path is string =>
  typeof path === "string" && path.length <= MAX_PATH_LENGTH && PATH_RE.test(path);
/** A whole path, or one relative to the pane's folder. A bare name is one too. */
export const isFilePath = (path: unknown): path is string =>
  isAbsolutePath(path) || typeof path === "string" && path.length <= MAX_PATH_LENGTH && RELATIVE_RE.test(path);

function reasonFor(failure: unknown): FileError {
  const error = failure instanceof ApiError
    ? fromHttpError(failure.status, { error: { code: failure.code ?? undefined } }) : failure;
  if (!isOvisError(error)) return "failed";
  if (error.code === "file_too_large" || error.details?.status === 413) return "too_large";
  if (error.kind === "forbidden" || error.kind === "unauthorized") return "denied";
  if (error.kind === "unreachable" || error.code === "machine_not_found") return "offline";
  return error.kind === "not_found" || error.kind === "timeout" ? error.kind : "failed";
}

function packet(id: number, seq: number, bytes: Uint8Array) {
  const out = Buffer.allocUnsafe(16 + bytes.length);
  [1, id, seq, FORMAT].forEach((n, i) => out.writeUInt32LE(n, i * 4));
  out.set(bytes, 16);
  return out;
}

/** Describes, then reads, the one file the player has open, on the PC and in the pane of the agent that named it. */
export function fileReader(config: HttpTransportOptions, send: Send, owner: AbortSignal, world: () => WorldModel,
  binary: (packet: Buffer) => void, blocked: () => boolean, timeout = STEP_TIMEOUT_MS) {
  const transport = createHttpTransport(config);
  type Held = { id: number; machineId: string; paneId: string; path: string; size?: number; abort: AbortController };
  let held: Held | undefined;

  function close() {
    held?.abort.abort();
    held = undefined;
  }
  owner.addEventListener("abort", close, { once: true });

  // Reports a failure only while its file is still open.
  async function step(file: Held, run: (signal: AbortSignal) => Promise<void>) {
    const late = AbortSignal.timeout(timeout);
    try {
      await run(AbortSignal.any([file.abort.signal, late]));
    } catch (error) {
      if (held !== file) return;
      held = undefined;
      send({ type: "file.end", stream_id: file.id, error: late.aborted ? "timeout" : reasonFor(error) });
    }
  }

  function open({ stream_id, agent_key, path }: Extract<FileRequest, { type: "file.open" }>) {
    close();
    const agent = world().agents[agent_key];
    const pc = agent && world().machines[agent.machineId];
    const end = (error: FileError) => send({ type: "file.end", stream_id, error });
    if (!isFilePath(path)) return end("failed");
    if (world().needsSnapshot || agent?.freshness !== "live" || pc?.state !== "connected") return end("offline");
    const file: Held = held = { id: stream_id, machineId: agent.machineId, paneId: agent.paneId, path, abort: new AbortController() };
    void step(file, async signal => {
      // Only this client keeps the host's candidates for a name that several files have.
      const host = createHostClient({ fetch: (url, init) => transport.fetch(url, { ...init, signal })
        .catch(() => { throw fromHttpError(503, null); }) });
      const info = await host.files.fetchFileInfo(path, file.paneId, file.machineId);
      if (held !== file) return;
      if ("candidates" in info) {
        const candidates = info.candidates.filter(isAbsolutePath).slice(0, MAX_CANDIDATES);
        if (!candidates.length) throw new Error("Malformed file candidates");
        held = undefined;
        return send({ type: "file.end", stream_id, error: "ambiguous", candidates });
      }
      if (!Number.isSafeInteger(info.size) || info.size < 0 || !isAbsolutePath(info.path)) throw new Error("Malformed file details");
      // Hidden characters go, but spaces stay: they are part of the name.
      const place = info.path.replace(/[\p{Cf}\p{Cs}\p{Zl}\p{Zp}]/gu, "");
      // Read what the host found: the pane's folder may have changed since.
      file.path = info.path;
      file.size = info.size;
      send({ type: "file.info", stream_id, path: isAbsolutePath(place) ? place : info.path,
        name: sanitizeText(info.name, 255) ?? path.split(/[\\/]/).at(-1), size: info.size,
        kind: kinds.includes(info.kind) ? info.kind : "binary",
        mime: /^[\w.+-]{1,64}\/[\w.+-]{1,64}$/.test(info.mime) ? info.mime : "application/octet-stream" });
    });
  }

  function read(file: Held) {
    const size = file.size!;
    file.size = undefined; // One read per open file.
    void step(file, async signal => {
      const end = (error?: FileError) => {
        held = undefined;
        send({ type: "file.end", stream_id: file.id, ...(error && { error }) });
      };
      if (size > MAX_FILE_BYTES) return end("too_large");
      const { bytes } = await createNativeClient({ transport }, file.machineId).files.read({ path: file.path, paneId: file.paneId, maxBytes: MAX_FILE_BYTES, signal });
      while (blocked()) {
        signal.throwIfAborted();
        await Bun.sleep(10);
      }
      if (held !== file) return;
      binary(packet(file.id, 0, bytes));
      end();
    });
  }

  return (msg: FileRequest) => {
    if (owner.aborted) return;
    if (msg.type === "file.open") {
      if (Object.keys(msg).every(key => openFields.has(key))) open(msg);
    } else if (held?.id === msg.stream_id) {
      if (msg.type === "file.close") close();
      else if (held.size !== undefined) read(held);
    }
  };
}
