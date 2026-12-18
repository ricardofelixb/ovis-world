import type { Send } from "../ipc/server";
import type { VoiceEvent } from "../ovis/protocol";
import { offline } from "./stt";

export interface VoiceConfig {
  via: "auto" | "vps" | "local-owner" | "offline" | "off";
  host?: (path: string, init?: RequestInit) => Promise<Response>;
}
const unset = "Voice input isn't set up";
const failed = "Couldn't transcribe that";

async function refusal(response: Response) {
  const body = await response.json().catch(() => null) as { error?: { message?: string } } | null;
  return typeof body?.error?.message === "string" ? `${unset}: ${body.error.message}` : unset;
}

async function hosted(host: NonNullable<VoiceConfig["host"]>, wav: Uint8Array, signal: AbortSignal, emit: (field: string, text: string) => void) {
  const body = new FormData();
  body.set("audio", new Blob([new Uint8Array(wav)], { type: "audio/wav" }), "take.wav");
  body.set("mode", "chat");
  body.set("polish", "1");
  const response = await host("/api/voice/transcribe", { method: "POST", body, signal });
  if (!response.ok) return refusal(response);
  if (!response.body) return failed;
  let done = false;
  function line(raw: string) {
    if (!raw.trim()) return;
    const event: VoiceEvent = JSON.parse(raw);
    if (event.type === "error" || typeof event.text !== "string") throw Error(failed);
    if (event.type === "done" && event.text.trim()) { done = true; emit("final", event.text); }
    else if (event.type === "delta" || (event.type === "polished" && done)) emit(event.type, event.text);
  }
  const decoder = new TextDecoder();
  let pending = "";
  for await (const bytes of response.body) {
    const lines = (pending + decoder.decode(bytes, { stream: true })).split("\n");
    pending = lines.pop()!;
    for (const raw of lines) line(raw);
  }
  line(pending + decoder.decode());
  return done ? "" : failed;
}

export async function dictation({ via, host }: VoiceConfig, send: Send, local = offline) {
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
  let active: AbortController | undefined;
  const cancel = () => { active?.abort(); active = undefined; };
  async function take(clip_id: number, wav: Uint8Array) {
    cancel();
    const controller = active = new AbortController();
    const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(90000)]);
    const emit = (field: string, text: string) => {
      if (!signal.aborted) send({ type: "voice.transcript", clip_id, [field]: text });
    };
    let error = reason;
    if (remote && host) {
      error = await hosted(host, wav, signal, emit).catch(() => failed);
      if (error && !signal.aborted) {
        remote = false;
        if (!canOffline) reason = error;
      }
    }
    if (!remote && canOffline && !signal.aborted) {
      try {
        const text = await local.transcribeLocal(wav, signal);
        error = text.trim() ? "" : failed;
        if (!error) emit("final", text);
      } catch { error = failed; }
    }
    if (active === controller) {
      active = undefined;
      send({ type: "voice.end", clip_id, error: signal.aborted ? failed : error });
    }
  }
  return { take, cancel, get reason() { return reason; } };
}
