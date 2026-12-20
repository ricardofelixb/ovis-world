import type { OvisTransport } from "@ovis/sdk/core";
export {
  SPEECH_DEFAULT_VOICE, SPEECH_MAX_CHARS, SPEECH_VOICES, type SpeechRequest, type SpeechVoice,
} from "@ovis-fork/packages/protocol/speech.ts";
export { speechChunks, speechText, wavFormat } from "@ovis-fork/apps/web/src/fork/voice/speech.ts";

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
