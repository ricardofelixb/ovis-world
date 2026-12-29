import type { Send } from "../ipc/server";
import { offline } from "./stt";

export type MissingDictation = "local" | "off";
const failed = "Couldn't transcribe that";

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

export function dictation(via: "offline" | "off", send: Send, local: LocalTranscriber = offline) {
  const missing: MissingDictation | undefined = via === "off" ? "off" : !local.availableLocal() ? "local" : undefined;
  const reason = missing === "off" ? "Voice input is off" : missing === "local" ? "Voice input isn't set up" : "";
  let active: AbortController | undefined;
  const cancel = () => { active?.abort(); active = undefined; };
  const wake = () => { if (!reason) local.wakeLocal?.(); };
  async function take(clip_id: number, wav: Uint8Array,
    deliver: (text: string, signal: AbortSignal) => Promise<boolean | string | DeliveryOutcome | (() => void)>) {
    cancel();
    const controller = active = new AbortController();
    const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(180000)]);
    let error = reason, text = "";
    if (!error && !signal.aborted) {
      try {
        text = await local.transcribeLocal(wav, signal);
        error = text.trim() ? "" : failed;
      } catch { error = failed; }
    }
    let afterReceipt: (() => void) | undefined;
    let counts: { sent?: number; skipped?: number } | undefined;
    if (!error && !signal.aborted) {
      const result = await deliver(text, signal).catch(() => false);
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
      send({ type: "voice.end", clip_id, error: receiptError, ...(counts && !signal.aborted && counts) });
      if (!receiptError) afterReceipt?.();
    }
  }
  return { take, cancel, wake, reason, missing };
}
