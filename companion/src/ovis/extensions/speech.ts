import type { OvisTransport } from "@ovis/sdk/core";

/** Pocket TTS's built-in English voices; the first is the default. */
export const SPEECH_VOICES = [
  "alba", "anna", "azelma", "bill_boerst", "caro_davy", "charles", "cosette", "eponine", "eve", "fantine", "george",
  "jane", "jean", "javert", "marius", "mary", "michael", "paul", "peter_yearsley", "stuart_bell", "vera",
] as const;
export type SpeechVoice = (typeof SPEECH_VOICES)[number];
export const SPEECH_DEFAULT_VOICE: SpeechVoice = "alba";

/** The longest stretch one speech synthesis request may carry. */
export const SPEECH_MAX_CHARS = 1000;

/**
 * Probe whether the connected Ovis host exposes POST /api/speech without triggering synthesis.
 * Speech-capable hosts answer 405 Method Not Allowed with Allow containing POST (or 200/204).
 */
export async function probeSpeech(transport: OvisTransport, signal: AbortSignal): Promise<boolean> {
  try {
    const response = await transport.fetch("/api/speech", { method: "GET", signal });
    void response.body?.cancel();
    if (response.status === 200 || response.status === 204) return true;
    if (response.status === 405) {
      return (response.headers.get("allow") ?? "")
        .split(",")
        .some(method => method.trim().toUpperCase() === "POST");
    }
    return false;
  } catch {
    return false;
  }
}
