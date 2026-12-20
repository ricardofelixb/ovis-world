import { setTimeout as delay } from "node:timers/promises";
import { createHttpTransport, createNativeClient, type HttpTransportOptions } from "../ovis/sdk";
import { imageMention } from "../ovis/protocol";
import { uploadPaneImage } from "../ovis/send";
import type { DeskAction, Send } from "./server";
import type { AgentRecord, OvisEvent, WorldModel } from "../model";
import type { focusedTerminal } from "../terminal/focus";
import { followReply } from "../voice/reply";
import { dictation, type VoiceConfig } from "../voice/dictation";

type Take = Extract<DeskAction, { type: "voice.begin" }> & { processing: boolean };

type Paste = Extract<DeskAction, { type: "image.begin" }> & { controller?: AbortController };

export function deskCard(config: HttpTransportOptions, voiceConfig: VoiceConfig, terminal: ReturnType<typeof focusedTerminal>,
  send: Send, signal: AbortSignal, world: () => WorldModel, publish: (event: OvisEvent) => void, binary: (packet: Buffer) => void) {
  const transport = createHttpTransport(config);
  const session = (agent: AgentRecord) => createNativeClient({ transport }, agent.machineId).sessions.get(agent.paneId);
  let voice: Awaited<ReturnType<typeof dictation>> | undefined;
  let take: Take | undefined;
  let paste: Paste | undefined;
  const clips = new Set<number>();
  let speech: AbortController | undefined;
  let pendingEnters = 0;
  let focused = "";
  let scope: AbortController | undefined;
  const current = () => terminal.focusedAgent(focused);
  void dictation(voiceConfig, send).then(value => {
    voice = value;
    if (Object.keys(world().agents).length) publish({ kind: "voice", at: Math.floor(performance.now()), enabled: !value.reason });
  });

  // The binary frame names only a clip. Never infer its destination from the
  // current focus, even when the same desk has been selected again.
  function valid({ agent_key, input_id }: Take | Paste) {
    const a = current();
    return !signal.aborted && focused === agent_key && terminal.inputId(agent_key) === input_id &&
      !!a && !a.pendingPrompt && a.attention !== "blocked";
  }
  function cancelPaste() {
    const bound = paste;
    paste = undefined;
    if (bound?.controller) {
      bound.controller.abort();
      send({ type: "image.end", clip_id: bound.clip_id, error: "Image paste cancelled. Check the prompt." });
    }
  }
  async function pasteImage(bound: Paste, png: Uint8Array) {
    const agent = current()!;
    bound.controller = new AbortController();
    const owner = AbortSignal.any([signal, bound.controller.signal, AbortSignal.timeout(15000)]);
    let error = "Image upload failed";
    try {
      const { path } = await uploadPaneImage(transport, agent.machineId, agent.paneId, png, owner);
      error = "Image insertion failed. Check the terminal.";
      if (paste === bound && valid(bound) && !owner.aborted &&
        await terminal.insert(bound.agent_key, bound.input_id, imageMention(path), owner)) error = "";
    } catch { /* Keep host errors and paths out of IPC. */ }
    if (paste === bound) {
      paste = undefined;
      send({ type: "image.end", clip_id: bound.clip_id, error });
    }
  }
  function cancel() {
    take = undefined;
    voice?.cancel();
  }
  function stop() {
    speech?.abort();
    speech = undefined;
  }
  function sync() {
    if (!current()) scope?.abort();
    if (paste && !valid(paste)) cancelPaste();
    if (take && !valid(take)) {
      if (take.processing) send({ type: "voice.end", clip_id: take.clip_id, error: "Terminal changed. Check the prompt." });
      cancel();
    }
    if (!terminal.inputId(focused)) {
      pendingEnters = 0;
      stop();
    } else if (current()?.pendingPrompt || current()?.attention === "blocked") stop();
  }
  signal.addEventListener("abort", () => { cancelPaste(); cancel(); stop(); }, { once: true });

  // Publish only whether an approval is pending. Prompt and held input text
  // stay on the host; insertion does its own fresh check, not this polling one.
  async function watch(owner: AbortSignal) {
    while (!owner.aborted) {
      const agent = current();
      if (!agent) return;
      const state = await session(agent).prompt({ signal: AbortSignal.any([owner, AbortSignal.timeout(4000)]) }).catch(() => null);
      const now = current();
      if (owner.aborted || !now || now.terminalId !== agent.terminalId ||
        now.paneId !== agent.paneId || now.target?.binding !== agent.target?.binding) return;
      if (state && !!state.prompt !== now.pendingPrompt) publish({ kind: "prompt", at: Math.floor(performance.now()),
        machineId: agent.machineId, paneId: agent.paneId, pending: !!state.prompt });
      await delay(1000, undefined, { signal: owner }).catch(() => {});
    }
  }

  function focus(key: string | null) {
    if ((key ?? "") === focused) return;
    stop();
    pendingEnters = 0;
    scope?.abort();
    cancelPaste();
    cancel();
    focused = key ?? "";
    if (!key) return;
    scope = new AbortController();
    void watch(AbortSignal.any([signal, scope.signal]));
  }

  terminal.onEnter = event => {
    if (event.signal.aborted || event.agent.key !== focused || terminal.inputId(focused) !== event.input_id || !pendingEnters) return;
    pendingEnters--;
    if (!speech || !event.evidence || !event.speak || !event.agent.capabilities.speak) return;
    const owner = AbortSignal.any([signal, speech.signal, event.signal]);
    void followReply(session(event.agent), transport, { ...event, signal: owner }, send, binary);
  };
  function action(msg: DeskAction) {
    switch (msg.type) {
      case "image.begin": {
        if (clips.has(msg.clip_id)) return;
        clips.add(msg.clip_id);
        if (!paste && !take && valid(msg)) {
          stop();
          paste = { type: msg.type, agent_key: msg.agent_key, input_id: msg.input_id, clip_id: msg.clip_id };
        }
        return;
      }
      case "image.cancel":
        if (paste?.clip_id === msg.clip_id) cancelPaste();
        return;
      case "image.paste": {
        clips.add(msg.id);
        if (paste?.controller && paste.clip_id === msg.id) return;
        if (!paste || paste.clip_id !== msg.id || !valid(paste)) {
          if (paste?.clip_id === msg.id) cancelPaste();
          return send({ type: "image.end", clip_id: msg.id, error: "No active paste for this terminal." });
        }
        void pasteImage(paste, msg.png);
        return;
      }
      case "voice.cancel": return cancel();
      case "voice.begin": {
        const { clip_id, agent_key, input_id } = msg;
        if (clips.has(clip_id)) return;
        clips.add(clip_id);
        cancel();
        const next: Take = { type: msg.type, clip_id, agent_key, input_id, processing: false };
        if (!paste && valid(next)) {
          stop();
          take = next;
        }
        return;
      }
      case "voice.clip": {
        // A late begin must not retroactively authorize an orphaned clip.
        clips.add(msg.id);
        const bound = take;
        if (bound?.processing && bound.clip_id === msg.id) return;
        if (!bound || bound.clip_id !== msg.id || !valid(bound) || !voice || voice.reason) {
          if (bound?.clip_id === msg.id) cancel();
          return send({ type: "voice.end", clip_id: msg.id, error: voice?.reason || "No active recording for this terminal." });
        }
        bound.processing = true;
        void voice.take(msg.id, msg.wav, async (text, owner) => take === bound && valid(bound) &&
          terminal.insert(bound.agent_key, bound.input_id, text, owner)).finally(() => { if (take === bound) take = undefined; });
        return;
      }
      case "speech.stop": return stop();
      case "terminal.key":
        // A racing Enter must neither submit the insertion nor queue behind it.
        if (take || paste) return;
        // Arm *before* dispatch, never wait for a transcript on the keyboard
        // path. A stop before the receipt, or overlapping Enters, stays silent.
        if (msg.key === "Enter" && !msg.text && !msg.shift && !msg.ctrl && !msg.alt && terminal.inputId(msg.agent_key) === msg.input_id) {
          stop();
          pendingEnters++;
          if (pendingEnters === 1 && msg.speak && current()?.capabilities.speak) speech = new AbortController();
        }
        break;
    }
    terminal.action(msg);
  }
  return { focus, action, sync, get enabled() { return !!voice && !voice.reason; } };
}
