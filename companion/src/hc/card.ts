import type { DeskAction, Send } from "../ipc/server";
import type { AgentRecord, OvisEvent, WorldModel } from "../model";
import { imageMention } from "../ovis/protocol";
import { insertTextProblem } from "../terminal/encode";
import type { focusedTerminal } from "../terminal/focus";
import { dictation, type LocalTranscriber, type VoiceConfig } from "../voice/dictation";
import type { SpeechEngine } from "../voice/engine";
import { voicePreview } from "../voice/reply";
import { hcSpeech } from "./speech";
import type { HcTerminals } from "./terminal";

const IMAGE_LIMIT = 8 * 1024 * 1024;
const changed = "Agent changed or unavailable. Check the desk.";
const blocked = "Resolve the prompt at the desk first.";
const resting = "Sit down and press Enter to wake this agent.";
const unconfirmed = "Couldn't confirm delivery. Check the desk before resending.";

type Action<T extends DeskAction["type"]> = Extract<DeskAction, { type: T }>;
type Desk = Pick<ReturnType<typeof focusedTerminal>, "focusedAgent" | "inputId" | "insert" | "action">;
type Pinned = { agent: AgentRecord; scope: HcTerminals };
type Seat = Pinned & { agent_key: string; input_id: string };
type Paste = Action<"image.begin"> & Seat & { upload?: AbortController };
type Take = (
  | (Action<"voice.begin"> & Seat)
  | (Action<"talk.begin"> & Pinned)
  | { type: "broadcast.begin"; clip_id: number; targets: Map<string, Pinned>; total: number }
) & { processing?: boolean };

export function hcCard(connection: () => HcTerminals | undefined, voiceConfig: VoiceConfig, terminal: Desk,
  send: Send, signal: AbortSignal, world: () => WorldModel, publish: (event: OvisEvent) => void, binary: (packet: Buffer) => void,
  engine: SpeechEngine, sample = voicePreview(engine, signal, send, binary), local?: LocalTranscriber) {
  let voice: Awaited<ReturnType<typeof dictation>> | undefined;
  let focused: string | null = null;
  let take: Take | undefined;
  let paste: Paste | undefined;
  const clips = new Set<number>();
  const speech = hcSpeech(connection, world, signal, send, binary, engine);
  // Do not pass a host to dictation, even if a legacy setting is still on disk.
  void dictation({ via: voiceConfig.via === "off" ? "off" : "offline" }, send, local).then(value => {
    voice = value;
    if (Object.keys(world().agents).length) publish({ kind: "voice", at: Math.floor(performance.now()), enabled: !value.reason });
  });

  const voiceEnd = (clip_id: number, error: string) => send({ type: "voice.end", clip_id, error });
  const imageEnd = (clip_id: number, error: string) => send({ type: "image.end", clip_id, error });
  function pin(agent_key: string, stamp?: string): Pinned | undefined {
    const agent = world().agents[agent_key];
    const scope = connection();
    if (scope && agent?.freshness === "live" && (stamp === undefined || agent.previewStamp === stamp) &&
        !signal.aborted && !world().needsSnapshot && scope.roster.terminalFor(agent)) return { agent, scope };
  }
  function live(bound: Pinned) {
    const next = pin(bound.agent.key, bound.agent.previewStamp);
    if (!next || next.scope.client !== bound.scope.client || next.agent.terminalId !== bound.agent.terminalId) return;
    return next.agent;
  }
  function seatValid(bound: Seat) {
    const agent = live(bound);
    return !!agent && focused === bound.agent_key && terminal.focusedAgent(bound.agent_key)?.terminalId === agent.terminalId &&
      terminal.inputId(bound.agent_key) === bound.input_id && !agent.pendingPrompt && agent.attention !== "blocked" &&
      world().machines[agent.machineId]?.drive === true;
  }
  function roamProblem(bound?: Pinned, lead = false): string {
    const agent = bound && live(bound);
    if (!agent || focused || !world().machines[agent.machineId]?.drive || (lead && (agent.helper || agent.parentKey))) return changed;
    if (agent.pendingPrompt || agent.attention === "blocked") return blocked;
    return agent.resting ? resting : "";
  }
  async function deliver(bound: Pinned, text: string, owner: AbortSignal): Promise<number | string> {
    const terminal = bound.scope.roster.terminalFor(bound.agent);
    if (!terminal) return changed;
    try {
      // hc waits up to 60 seconds for a person's draft. Never retry a missing receipt.
      const result = await bound.scope.client.call<{ turn: number }>("terminal.send", { terminal: terminal.address, text },
        AbortSignal.any([owner, AbortSignal.timeout(65000)]));
      return Number.isSafeInteger(result?.turn) && result.turn >= 0 ? result.turn : unconfirmed;
    } catch (error) {
      const kind = error instanceof Error && "kind" in error ? error.kind : undefined;
      return kind === "blocked" ? blocked : kind === "not_found" || kind === "finished" ? changed : unconfirmed;
    }
  }
  async function pasteImage(bound: Paste, png: Uint8Array) {
    const target = bound.scope.roster.terminalFor(bound.agent);
    if (!target || png.byteLength > IMAGE_LIMIT) {
      paste = undefined;
      return imageEnd(bound.clip_id, target ? "Images over 8 MB cannot be pasted." : changed);
    }
    bound.upload = new AbortController();
    const owner = AbortSignal.any([signal, bound.upload.signal, AbortSignal.timeout(15000)]);
    let error = "Image upload failed";
    try {
      const { path } = await bound.scope.client.call<{ path: string }>("terminal.put", {
        terminal: target.address, name: "image.png", data: Buffer.from(png.buffer, png.byteOffset, png.byteLength).toString("base64"),
      }, owner);
      error = "Image insertion failed. Check the terminal.";
      if (typeof path === "string" && path && paste === bound && seatValid(bound) && !owner.aborted) {
        if (await terminal.insert(bound.agent_key, bound.input_id, imageMention(path), owner)) error = "";
      }
    } catch { /* Do not print hc diagnostics or paths. */ }
    if (paste === bound) {
      paste = undefined;
      imageEnd(bound.clip_id, error);
    }
  }
  function cancelPaste() {
    const bound = paste;
    paste = undefined;
    if (bound) {
      bound.upload?.abort();
      imageEnd(bound.clip_id, "Image paste cancelled. Check the prompt.");
    }
  }
  function cancelTake(error?: string) {
    if (error && take) voiceEnd(take.clip_id, error);
    take = undefined;
    voice?.cancel();
  }
  function sync() {
    if (paste && !seatValid(paste)) cancelPaste();
    if (take?.type === "voice.begin" && !seatValid(take)) cancelTake("Terminal changed. Check the prompt.");
    // Do not abort a roaming RPC that might already have delivered. Its receipt
    // (or lack of one) is the only evidence we can report for that send.
    if (take?.type === "talk.begin" && !take.processing) {
      const error = roamProblem(take);
      if (error) cancelTake(error);
    }
    if (take?.type === "broadcast.begin" && !take.processing) {
      for (const [key, bound] of take.targets) if (roamProblem(bound, true)) take.targets.delete(key);
    }
    speech.sync();
  }
  function focus(key: string | null) {
    if (key === focused) return;
    speech.stop();
    if (take) cancelTake(take.type === "voice.begin" ? "Terminal changed. Check the prompt." : changed);
    cancelPaste();
    focused = key;
  }
  signal.addEventListener("abort", () => { cancelTake(); cancelPaste(); }, { once: true });

  function start(bound: Take) {
    const error = !voice || voice.reason ? voice?.reason || "Voice input isn't set up" : "";
    if (error) return voiceEnd(bound.clip_id, error);
    take = bound;
    voice?.wake();
  }
  function action(msg: DeskAction) {
    switch (msg.type) {
      case "voice.begin": case "image.begin": {
        if (clips.has(msg.clip_id)) return;
        clips.add(msg.clip_id);
        const pinned = pin(msg.agent_key);
        const bound = pinned && { ...pinned, ...msg };
        if (take || paste || !bound || !seatValid(bound)) {
          const error = "No active terminal input. Check the desk.";
          return msg.type === "voice.begin" ? voiceEnd(msg.clip_id, error) : imageEnd(msg.clip_id, error);
        }
        if (bound.type === "image.begin") paste = bound;
        else start(bound);
        return;
      }
      case "image.cancel":
        if (paste?.clip_id === msg.clip_id) cancelPaste();
        return;
      case "image.paste": {
        if (paste?.clip_id !== msg.id) {
          if (clips.has(msg.id)) return;
          clips.add(msg.id);
          return imageEnd(msg.id, "No active paste for this terminal.");
        }
        if (!paste.upload && seatValid(paste)) void pasteImage(paste, msg.png);
        return;
      }
      case "voice.cancel":
        speech.stop();
        return cancelTake();
      case "talk.begin": {
        if (clips.has(msg.clip_id)) return;
        clips.add(msg.clip_id);
        const bound = pin(msg.agent_key, msg.stamp);
        const error = roamProblem(bound);
        if (!bound || error || take || paste) return voiceEnd(msg.clip_id, error || changed);
        speech.stop();
        start({ ...msg, ...bound });
        if (take && msg.voice) engine.wake(msg.voice);
        return;
      }
      case "broadcast.begin": {
        if (clips.has(msg.clip_id)) return;
        clips.add(msg.clip_id);
        const targets = new Map<string, Pinned>();
        const seen = new Set<string>();
        for (const entry of msg.targets.slice(0, 12)) {
          const bound = pin(entry.agent_key, entry.stamp);
          const address = bound?.scope.roster.terminalFor(bound.agent)?.address;
          if (bound && address && !seen.has(address) && !roamProblem(bound, true)) {
            seen.add(address);
            targets.set(entry.agent_key, bound);
          }
        }
        if (take || paste || !targets.size) return voiceEnd(msg.clip_id, "No available agents.");
        speech.stop();
        start({ type: msg.type, clip_id: msg.clip_id, targets, total: Math.min(12, msg.targets.length) });
        return;
      }
      case "broadcast.drop":
        if (take?.type === "broadcast.begin" && take.clip_id === msg.clip_id) take.targets.delete(msg.agent_key);
        return;
      case "voice.clip": {
        const bound = take;
        if (!bound || bound.clip_id !== msg.id || !voice) {
          if (clips.has(msg.id)) return;
          clips.add(msg.id);
          return voiceEnd(msg.id, "No active recording for this terminal.");
        }
        if (bound.processing) return;
        bound.processing = true;
        void voice.take(msg.id, msg.wav, async (text, owner) => {
          if (take !== bound || owner.aborted) return changed;
          if (insertTextProblem(text)) return "Text must be a single line without control characters or line breaks.";
          if (bound.type === "voice.begin") {
            if (!seatValid(bound)) return "Terminal changed. Check the prompt.";
            return terminal.insert(bound.agent_key, bound.input_id, text, owner);
          }
          if (bound.type === "talk.begin") {
            const result = roamProblem(bound) || await deliver(bound, text, owner);
            if (typeof result === "string") return result;
            const voice = bound.voice;
            if (!voice) return true;
            // The game opens its reply stream only after seeing voice.end.
            return () => speech.answer(bound.scope, bound.agent, {
              agent_key: bound.agent_key, confirm_id: `talk-${bound.clip_id}`, voice,
            }, result, text);
          }
          const results = await Promise.all([...bound.targets.values()].map(target => roamProblem(target, true) || deliver(target, text, owner)));
          const errors = results.filter((result): result is string => typeof result === "string");
          const sent = results.length - errors.length;
          const error = sent ? "" : new Set(errors).size === 1 ? errors[0]! : "Couldn't deliver to any agent. Check the desks.";
          return { error, sent, skipped: bound.total - sent };
        }).finally(() => { if (take === bound) take = undefined; });
        return;
      }
      case "speech.stop": case "speech.preview":
        speech.stop();
        return sample.action(msg);
      case "speech.replay": {
        const bound = pin(msg.agent_key, msg.stamp);
        if (focused || take || paste) return;
        if (!bound) return speech.unavailable(msg);
        sample.stop();
        return speech.replay(bound.scope, bound.agent, msg);
      }
      case "terminal.key":
        // Don't queue a human Enter behind an in-flight insertion.
        if (take || paste) return;
        break;
    }
    terminal.action(msg);
  }
  return { action, focus, sync, get enabled() { return !!voice && !voice.reason; }, get missing() { return voice?.missing; } };
}
