import type { HcTerminals } from "./terminal";

const EXEC_SECONDS = 20;
export const execDeadline = () => AbortSignal.timeout(EXEC_SECONDS * 1000);
export type ExecClient = Pick<HcTerminals["client"], "call">;
export type ExecPlace = { on?: string; cwd?: string };

export const rpcKind = (error: unknown) => error && typeof error === "object" && "kind" in error ? error.kind : undefined;
export const offlineExec = (error: unknown) => ["machine_unknown", "unavailable", "needs_update"].includes(String(rpcKind(error)))
  || error instanceof Error && error.message === "hc disconnected";

function decodeStream(encoded: string) {
  const bytes = Buffer.from(encoded, "base64");
  if (bytes.toString("base64") !== encoded) throw new Error("Invalid machine output encoding");
  return bytes;
}

/** Check the exit before interpreting either stream. hc sends arbitrary bytes, not UTF-8. */
export async function exec(client: ExecClient, place: ExecPlace, argv: string[], signal: AbortSignal, env?: Record<string, string>, timeout = EXEC_SECONDS) {
  const result = await client.call<{ code?: number; stdout?: string; stderr?: string; truncated?: boolean; timed_out?: boolean }>(
    "machine.exec", { ...place, argv, timeout, ...(env && { env }) }, signal);
  signal.throwIfAborted();
  if (result?.timed_out === true) throw new DOMException("Machine command timed out", "TimeoutError");
  if (result?.timed_out !== false || result.truncated !== false || !Number.isInteger(result.code)
    || typeof result.stdout !== "string" || typeof result.stderr !== "string") throw new Error("Incomplete machine command");
  return { code: result.code!, stdout: decodeStream(result.stdout), stderr: decodeStream(result.stderr) };
}
