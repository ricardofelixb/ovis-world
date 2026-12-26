import type { Send } from "../ipc/server";
import type { VoiceEvent } from "../ovis/protocol";
import { offline } from "./stt";

export interface VoiceConfig {
  via: "auto" | "vps" | "local-owner" | "offline" | "off";
  host?: (path: string, init?: RequestInit) => Promise<Response>;
}
/** Where speech to text isn't set up: on this PC, in Ovis, or turned off in the config. */
export type MissingDictation = "local" | "host" | "off";
const unset = "Voice input isn't set up";
const failed = "Couldn't transcribe that";

async function refusal(response: Response) {
  const body = await response.json().catch(() => null) as { error?: { message?: string } } | null;
  return typeof body?.error?.message === "string" ? `${unset}: ${body.error.message}` : unset;
}

async function hosted(host: NonNullable<VoiceConfig["host"]>, wav: Uint8Array, signal: AbortSignal) {
  const body = new FormData();
  body.set("audio", new Blob([new Uint8Array(wav)], { type: "audio/wav" }), "take.wav");
  body.set("mode", "terminal");
  body.set("polish", "0");
  const response = await host("/api/voice/transcribe", { method: "POST", body, signal });
  if (!response.ok) return { error: await refusal(response), text: "" };
  if (!response.body) throw Error();
  let text = "";
  function line(raw: string) {
    if (!raw.trim()) return;
    const event: VoiceEvent = JSON.parse(raw);
    if (event.type === "error" || typeof event.text !== "string") throw Error(failed);
    if (event.type === "polished" && text) return;
    if (text || (event.type !== "delta" && event.type !== "done")) throw Error();
    if (event.type === "done") {
      if (!event.text.trim()) throw Error();
      text = event.text;
    }
  }
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let pending = "";
  for await (const bytes of response.body) {
    const lines = (pending + decoder.decode(bytes, { stream: true })).split("\n");
    pending = lines.pop()!;
    for (const raw of lines) line(raw);
  }
  line(pending + decoder.decode());
  return { error: text ? "" : failed, text };
}

export interface DeliveryOutcome {
  error: string;
  sent?: number;
  skipped?: number;
}

export interface LocalTranscriber {
  availableLocal(): boolean;
  transcribeLocal(wav: Uint8Array, signal?: AbortSignal): Promise<string>;
  wakeLocal?(): void;
}

export async function dictation({ via, host }: VoiceConfig, send: Send, local: LocalTranscriber = offline) {
  let reason = via === "off" ? "Voice input is off" : unset;
  let remote = false;
  if (host && ["auto", "vps", "local-owner"].includes(via)) {
    try {
      const response = await host("/api/voice", { signal: AbortSignal.timeout(4000) });
      if (!response.ok) reason = await refusal(response);
      else remote = (await response.json() as { configured?: boolean }).configured === true;
    } catch { /* unavailable */ }
  }
  const canOffline = (via === "offline" || via === "auto") && local.availableLocal();
  if (canOffline || remote) reason = "";
  const missing: MissingDictation | undefined = !reason ? undefined : via === "off" ? "off" : via === "offline" ? "local" : "host";
  let active: AbortController | undefined;
  const cancel = () => { active?.abort(); active = undefined; };
  const wake = () => { if (canOffline && !remote) local.wakeLocal?.(); };
  async function take<T = boolean>(clip_id: number, wav: Uint8Array,
    deliver: (text: string, signal: AbortSignal, prepared?: Promise<T | undefined>) => Promise<boolean | string | DeliveryOutcome | (() => void)>,
    prepare?: (signal: AbortSignal) => Promise<T>) {
    cancel();
    const controller = active = new AbortController();
    const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(180000)]);
    const prepared = prepare?.(signal).catch(() => undefined);
    let { error, text } = remote && host ? await hosted(host, wav, signal).catch(() => ({ error: failed, text: "" }))
      : { error: reason, text: "" };
    if (canOffline && (!remote || error) && !signal.aborted) {
      try {
        text = await local.transcribeLocal(wav, signal);
        error = text.trim() ? "" : failed;
      } catch { error = failed; }
    }
    // Auto can choose a local transcriber, never a second delivery path.
    let afterReceipt: (() => void) | undefined;
    let counts: { sent?: number; skipped?: number } | undefined;
    if (!error && !signal.aborted) {
      const result = await deliver(text, signal, prepared).catch(() => false);
      if (typeof result === "string") error = result;
      else if (typeof result === "function") afterReceipt = result;
      else if (result && typeof result === "object") {
        error = result.error;
        counts = {
          ...(result.sent !== undefined && { sent: result.sent }),
          ...(result.skipped !== undefined && { skipped: result.skipped }),
        };
      } else if (!result) error = "Couldn't confirm insertion. Check the terminal.";
    }
    if (active === controller) {
      active = undefined;
      const receiptError = signal.aborted ? failed : error;
      if (prepared && receiptError) controller.abort();
      send({ type: "voice.end", clip_id, error: receiptError, ...(counts && !signal.aborted && counts) });
      if (!receiptError) afterReceipt?.();
    }
  }
  return { take, cancel, wake, reason, missing };
}
