import { setTimeout as delay } from "node:timers/promises";
import type { Send, startIpc } from "./server";
import type { OvisEvent, WorldModel } from "../model";
import { prepareReply } from "../voice/reply";
import { confirmedSender } from "../ovis/send";
import { dictation, type VoiceConfig } from "../voice/dictation";

export function deskCard(config: Parameters<typeof confirmedSender>[0], voiceConfig: VoiceConfig,
  send: Send, signal: AbortSignal, world: () => WorldModel, publish: (event: OvisEvent) => void, binary: (packet: Buffer) => void) {
  const sender = confirmedSender(config, signal);
  let voice: Awaited<ReturnType<typeof dictation>> | undefined;
  function syncVoice() {
    publish({ kind: "voice", at: Math.floor(performance.now()), enabled: !!voice && !voice.reason });
  }
  const ready = dictation(voiceConfig, send).then(value => {
    voice = value;
    if (Object.keys(world().agents).length) syncVoice();
    return value;
  });
  let speech = new AbortController();
  let binding = "";
  function stopSpeech() {
    speech.abort();
    speech = new AbortController();
    binding = "";
  }
  let focused = "";
  let scope: AbortController | undefined;
  const current = () => world().agents[focused];
  signal.addEventListener("abort", () => voice?.cancel(), { once: true });

  // Only inspect the focused pane. Don't put prompt text or restored input in
  // roster snapshots, or retain either after the focus changes.
  async function watch(agent_key: string, owner: AbortSignal) {
    const voice = await ready;
    while (!owner.aborted) {
      const agent = current();
      if (!agent || agent.freshness !== "live" || agent.helper) return;
      const state = await sender.card(agent, AbortSignal.any([owner, AbortSignal.timeout(4000)]))
        .catch(() => ({ reason: "Couldn't check for a prompt", pending: agent.pendingPrompt, question: "", options: [] }));
      const now = current();
      if (owner.aborted || !now || now.freshness !== "live" || now.terminalId !== agent.terminalId || now.target?.binding !== agent.target?.binding) return;
      if (state.pending !== now.pendingPrompt) publish({ kind: "prompt", at: Math.floor(performance.now()),
        machineId: agent.machineId, paneId: agent.paneId, pending: state.pending });
      if (state.pending) voice.cancel();
      send({ type: "card.state", agent_key, ...state, voice: voice.reason });
      await delay(1000, undefined, { signal: owner }).catch(() => {});
    }
  }

  function focus(key: string | null) {
    stopSpeech();
    scope?.abort();
    voice?.cancel();
    focused = key ?? "";
    if (!key) return;
    scope = new AbortController();
    void watch(key, AbortSignal.any([signal, scope.signal]));
  }
  const action: NonNullable<Parameters<typeof startIpc>[3]> = msg => {
    if (msg.type === "voice.cancel") voice?.cancel();
    else if (msg.type === "voice.clip") {
      const agent = current();
      if (voice && !voice.reason && agent?.freshness === "live" && !agent.pendingPrompt && !agent.helper) void voice.take(msg.id, msg.wav);
      else send({ type: "voice.end", clip_id: msg.id, error: voice?.reason || "Couldn't transcribe that" });
    } else if (msg.type === "speech.stop") {
      if (msg.agent_key === focused) stopSpeech();
    } else if (msg.type === "send.confirmed") {
      const selection = scope;
      // A stop during preflight also disarms the eventual receipt. Never
      // pass this signal to the send itself.
      let playback = speech.signal;
      let begin: Awaited<ReturnType<typeof prepareReply>> | undefined;
      void sender.confirm(msg, () => selection === scope ? current() : undefined, async (agent, session, host) => {
        if (selection !== scope || !selection || playback.aborted) return;
        stopSpeech();
        if (msg.speak !== true) return;
        playback = speech.signal;
        binding = msg.target_binding;
        begin = await prepareReply(session, host, agent, msg,
          AbortSignal.any([signal, selection.signal, playback]), send, binary);
      }).then(result => {
        if (!result) return;
        send(result);
        if (result.outcome === "sent" && selection === scope && !playback.aborted) void begin?.();
      });
    }
  };
  function syncSpeech() {
    const agent = current();
    if (binding && (!agent || agent.freshness !== "live" || agent.helper || agent.target?.binding !== binding)) stopSpeech();
  }
  return { focus, action, syncSpeech, get enabled() { return !!voice && !voice.reason; } };
}
