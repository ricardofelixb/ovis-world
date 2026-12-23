import { VoiceInstallError, type voiceInstaller } from "../voice/install";
import type { MissingDictation } from "../voice/dictation";
import type { Send } from "./server";

export type VoicesRequest = { type: "voices.install" | "voices.cancel" | "voices.remove" };

// The player's switch for the voice engine on this PC. Only their request starts a download.
export function voiceControl(installer: ReturnType<typeof voiceInstaller>,
  missing: () => MissingDictation | undefined, send: Send, owner: AbortSignal) {
  let work: Promise<void> | undefined;
  let cancel: AbortController | undefined;
  let received = 0, error: string | undefined, unsupported = false;
  let sent = "";

  // Sends the status if it changed.
  function sync() {
    const frame = { type: "voices.status", state: unsupported ? "unsupported" : installer.status(), received, total: installer.total,
      ...error && { error }, ...missing() && { dictation_missing: missing() } };
    const text = JSON.stringify(frame);
    if (text === sent) return;
    sent = text;
    send(frame);
  }

  async function install() {
    cancel = new AbortController();
    const progress = setInterval(sync, 250);
    try {
      const installing = installer.install(AbortSignal.any([owner, cancel.signal]), bytes => { received = bytes; });
      sync();
      await installing;
    } catch (failure) {
      const reason = failure instanceof VoiceInstallError ? failure.reason : "failed";
      if (reason === "unsupported") unsupported = true;
      else if (!owner.aborted && !cancel.signal.aborted) error = reason;
    } finally {
      clearInterval(progress);
      received = 0;
    }
  }

  function action({ type }: VoicesRequest) {
    if (type === "voices.cancel") return cancel?.abort();
    if (work || owner.aborted) return;
    error = undefined;
    work = (type === "voices.install" ? install() : installer.remove().catch(() => { error = "remove-failed"; })).finally(() => {
      work = undefined;
      sync();
    });
    sync();
  }

  return { action, sync, idle: async () => { await work; } };
}
