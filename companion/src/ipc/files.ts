export type FileRequest = { type: "file.open"; stream_id: number; agent_key: string; path: string }
  | { type: "file.read" | "file.close"; stream_id: number };
export type FileError = "not_found" | "denied" | "too_large" | "offline" | "timeout" | "failed";

/** One packet, and half of what the link holds before it drops. */
export const MAX_FILE_BYTES = 4 * 1024 * 1024;
export const MAX_CANDIDATES = 10;
export const fileOpenFields = new Set(["v", "type", "stream_id", "agent_key", "path"]);

export function filePacket(id: number, bytes: Uint8Array) {
  const out = Buffer.allocUnsafe(16 + bytes.length);
  [1, id, 0, 5].forEach((n, i) => out.writeUInt32LE(n, i * 4));
  out.set(bytes, 16);
  return out;
}
