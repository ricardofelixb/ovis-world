import { setTimeout as delay } from "node:timers/promises";
import { createHttpTransport, createNativeClient, isOvisError, type HttpTransportOptions } from "../ovis/sdk";
import { imageMention } from "../ovis/protocol";
import { cachedPassiveLoader, verifiedOccupant, type PreviewShared, type VerifiedPane } from "../ovis/preview";
import { canDrive, uploadPaneImage } from "../ovis/send";
import { prepareSubmit, type PreparedSubmit } from "../ovis/submit";
import type { DeskAction, Send } from "./server";
import type { AgentRecord, OvisEvent, WorldModel } from "../model";
import type { focusedTerminal } from "../terminal/focus";
import { dictation, type DeliveryOutcome, type VoiceConfig } from "../voice/dictation";
import type { SpeechEngine } from "../voice/engine";
import { speechChannel, voicePreview } from "../voice/reply";

type RoamTarget = { agent_key: string; stamp: string; agent: AgentRecord; sending?: boolean; liveKey?: string; unbound?: boolean; submitter?: PreparedSubmit };
type Talk = Extract<DeskAction, { type: "talk.begin" }> & RoamTarget;
type Broadcast = { type: "broadcast.begin"; clip_id: number; targets: RoamTarget[]; total: number };
type Take = (Extract<DeskAction, { type: "voice.begin" }> | Talk | Broadcast) & { processing: boolean };
const changed = "Agent changed or unavailable. Check the desk.";

type Paste = Extract<DeskAction, { type: "image.begin" }> & { controller?: AbortController };

export function deskCard(config: HttpTransportOptions, voiceConfig: VoiceConfig, terminal: ReturnType<typeof focusedTerminal>,
  send: Send, signal: AbortSignal, world: () => WorldModel, publish: (event: OvisEvent) => void, binary: (packet: Buffer) => void,
  engine: SpeechEngine, sample = voicePreview(engine, signal, send, binary), preview?: PreviewShared, onWatchChange?: () => void) {
  const transport = createHttpTransport(config);
  const session = (agent: AgentRecord) => createNativeClient({ transport }, agent.machineId).sessions.get(agent.paneId);
  // check() fires 3 concurrent requests (health, passive, prompt); pre-open 3 TLS sockets while recording.
  const preconnect = () => {
    if (config.fetchImpl || !fetch.preconnect) return;
    for (let i = 0; i < 3; i++) fetch.preconnect(config.url);
  };
  let voice: Awaited<ReturnType<typeof dictation>> | undefined;
  let take: Take | undefined;
  let paste: Paste | undefined;
  const clips = new Set<number>();
  const speech = speechChannel(config, world, signal, send, binary, engine, sample, preview, onWatchChange, preconnect);
  let focused = "";
  let scope: AbortController | undefined;
  const current = () => terminal.focusedAgent(focused);
  void dictation(voiceConfig, send).then(value => {
    voice = value;
    if (Object.keys(world().agents).length) publish({ kind: "voice", at: Math.floor(performance.now()), enabled: !value.reason });
  });

  function validRoamTarget(bound: RoamTarget, requireSpeak: boolean, requireLead: boolean): boolean {
    const { agent, stamp } = bound;
    const liveKey = bound.liveKey ?? agent.key;
    let a = world().agents[liveKey];
    let promoted = false;
    if (!a && bound.sending && bound.unbound && !agent.target) {
      a = Object.values(world().agents).find(c => c.freshness === "live" &&
        c.machineId === agent.machineId && c.workspaceId === agent.workspaceId &&
        c.paneId === agent.paneId && c.terminalId === agent.terminalId && c.agentKind === agent.agentKind);
      promoted = !!a;
    }
    const canPromote = Boolean(bound.sending && bound.unbound && !agent.target && a?.previewStamp);
    const sameStamp = a?.previewStamp === stamp || canPromote;
    const sameTarget = a?.target?.binding === agent.target?.binding || canPromote;
    const ok = !!stamp && !!a?.previewStamp && sameStamp &&
      a.machineId === agent.machineId && a.paneId === agent.paneId && a.terminalId === agent.terminalId && a.workspaceId === agent.workspaceId &&
      !!a.agentKind?.trim() && a.agentKind === agent.agentKind && sameTarget && a.freshness === "live" &&
      world().machines[a.machineId]?.drive === true && (!requireSpeak || a.capabilities.speak) && a.capabilities.dictate && !a.refusal &&
      (!requireLead || (!a.helper && !a.parentKey)) && !a.pendingPrompt && a.attention !== "blocked";
    if (ok && a?.previewStamp && canPromote && (promoted || a.previewStamp !== stamp)) {
      bound.liveKey = a.key;
      bound.stamp = a.previewStamp;
      bound.agent = a;
      bound.unbound = !a.target;
    }
    return ok;
  }

  // The binary frame names only a clip. Never infer its destination from the
  // current focus, even when the same desk has been selected again.
  function valid(bound: Take | Paste): boolean {
    if (bound.type === "talk.begin") {
      return !signal.aborted && !focused && !world().needsSnapshot && validRoamTarget(bound, true, false);
    }
    if (bound.type === "broadcast.begin") {
      return !signal.aborted && !focused && !world().needsSnapshot &&
        bound.targets.some(t => t.sending || validRoamTarget(t, false, true));
    }
    const { agent_key, input_id } = bound;
    const a = current();
    return !signal.aborted && focused === agent_key && terminal.inputId(agent_key) === input_id &&
      !!a && !a.pendingPrompt && a.attention !== "blocked";
  }

  function sendErrorMessage(error: unknown): string {
    if (isOvisError(error)) {
      if (error.code === "input_draft") return "Unsent draft. Clear it at the desk first.";
      if (error.code === "read_only") return "Drive permission required.";
      if (["agent_not_ready", "pending_target_changed", "session_target_unsupported", "agent_only_unsupported"].includes(error.code)) return changed;
    }
    return "Couldn't confirm delivery. Check the desk before resending.";
  }
  const deliveryDeadline = (owner: AbortSignal) => AbortSignal.any([owner, AbortSignal.timeout(15000)]);
  async function check(bound: Take & Talk, deadline: AbortSignal, occupant: Promise<VerifiedPane | undefined>) {
    const stale = () => take !== bound || !valid(bound) || deadline.aborted;
    const { agent } = bound;
    const [drive, pane, prompt] = await Promise.all([canDrive(transport, deadline), occupant, session(agent).prompt({ signal: deadline })]);
    if (!drive) return { error: "Drive permission required." };
    if (!pane) return { error: changed };
    if (prompt.prompt !== null || prompt.restored || pane.agent_status === "blocked") return { error: "Resolve the prompt at the desk first." };
    return stale() ? { error: changed } : { error: "", pane };
  }
  async function verify(bound: Take & Talk, deadline: AbortSignal, preflight?: Promise<VerifiedPane | undefined>) {
    const stale = () => take !== bound || !valid(bound) || deadline.aborted;
    if (preflight) {
      // A refusal or outage during STT may have cleared. Reuse only a success.
      const pane = await preflight;
      if (stale()) return { error: changed };
      if (pane) return { error: "", pane };
    }
    return check(bound, deadline, verifiedOccupant(transport, bound.agent, deadline, "submit"));
  }
  async function submit(bound: Take & Talk, text: string, owner: AbortSignal, preflight?: Promise<VerifiedPane | undefined>): Promise<string | (() => void)> {
    const { agent } = bound;
    const pc = session(agent);
    const confirm_id = `talk-${bound.clip_id}`;
    const deadline = deliveryDeadline(owner);
    let arm: Awaited<ReturnType<typeof speech.talk>> = undefined;
    let submitted = false;
    try {
      try {
        if (!bound.voice) bound.submitter?.attach(deadline);
        const pre = await verify(bound, deadline, preflight);
        if (pre.error) return pre.error;
        if (bound.voice) {
          bound.submitter?.attach(deadline);
          let postVerify: Promise<{ error: string; timedOut?: boolean }> | undefined;
          arm = await speech.talk({ agent_key: agent.key, confirm_id, voice: bound.voice }, world().agents[agent.key]!, text, deadline, {
            before: pre.pane,
            after: (panePromise, readSignal) => {
              postVerify = check(bound, deadline, panePromise)
                .then(result => result.error === changed && !result.pane && readSignal.aborted && !deadline.aborted
                  ? { error: "", timedOut: true } : { error: result.error })
                .catch(() => ({ error: "Couldn't verify this desk. Not sent." }));
            },
          });
          const post = postVerify ? await postVerify : undefined;
          const changedDuringRead = !post || post.timedOut
            ? (await verify(bound, deadline)).error
            : post.error || (take !== bound || !valid(bound) || deadline.aborted ? changed : "");
          if (changedDuringRead) return changedDuringRead;
        }
      } catch { return "Couldn't verify this desk. Not sent."; }
      const before = { agent: world().agents[agent.key]!, startedAt: performance.now() };
      bound.sending = true;
      arm?.dispatching();
      const submitter = bound.submitter;
      if (submitter) await submitter.send(text, deadline);
      else await pc.send(text, { signal: deadline, ...agent.target && { target: agent.target } });
      submitted = true;
      // Godot must see the successful receipt before any reply or playback error.
      return () => { if (bound.voice && !arm?.finish(before)) speech.unavailable(agent.key, confirm_id); };
    } catch (error) {
      return sendErrorMessage(error);
    } finally {
      bound.submitter?.dispose();
      bound.submitter = undefined;
      if (!submitted) arm?.finish();
    }
  }
  async function submitBroadcast(bound: Take & Broadcast, text: string, owner: AbortSignal): Promise<DeliveryOutcome> {
    if (take !== bound || owner.aborted) return { error: changed, sent: 0, skipped: bound.total };
    const deadline = deliveryDeadline(owner);
    const loadPassive = cachedPassiveLoader(transport, deadline);
    const drivePromise = canDrive(transport, deadline).catch(() => false);
    try {
      const results = await Promise.all([...bound.targets].map(async t => {
        if (take !== bound || deadline.aborted || !bound.targets.includes(t) || !validRoamTarget(t, false, true)) return changed;
        t.submitter?.attach(deadline);
        try {
          const [drive, pane, prompt] = await Promise.all([
            drivePromise,
            verifiedOccupant(transport, t.agent, deadline, "submit", loadPassive),
            session(t.agent).prompt({ signal: deadline }),
          ]);
          if (!drive) return "Drive permission required.";
          if (!pane) return changed;
          if (prompt.prompt !== null || prompt.restored || pane.agent_status === "blocked") {
            return "Resolve the prompt at the desk first.";
          }
          if (take !== bound || deadline.aborted || !bound.targets.includes(t) || !validRoamTarget(t, false, true)) return changed;
          t.sending = true;
          const submitter = t.submitter;
          if (submitter) await submitter.send(text, deadline);
          else await session(t.agent).send(text, { signal: deadline, ...t.agent.target && { target: t.agent.target } });
          return "";
        } catch (error) {
          return sendErrorMessage(error);
        } finally {
          t.submitter?.dispose();
          t.submitter = undefined;
        }
      }));
      if (!(await drivePromise)) return { error: "Drive permission required.", sent: 0, skipped: bound.total };
      const sent = results.filter(r => r === "").length;
      const failures = results.filter(r => r !== "");
      const skipped = bound.total - sent;
      if (sent > 0) return { error: "", sent, skipped };
      const unique = new Set(failures);
      const sharedReason = unique.size === 1 ? [...unique][0] : "";
      return { error: sharedReason || "Couldn't deliver to any agent. Check the desks.", sent: 0, skipped };
    } finally {
      for (const t of bound.targets) {
        t.submitter?.dispose();
        t.submitter = undefined;
      }
    }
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
  function disposeTake(target: Take | undefined) {
    if (target?.type === "talk.begin") {
      target.submitter?.dispose();
      target.submitter = undefined;
    } else if (target?.type === "broadcast.begin") {
      for (const t of target.targets) {
        t.submitter?.dispose();
        t.submitter = undefined;
      }
    }
  }
  function cancel() {
    if (take?.type === "talk.begin") speech.stop();
    disposeTake(take);
    take = undefined;
    voice?.cancel();
  }
  function sync() {
    if (!current()) scope?.abort();
    if (paste && !valid(paste)) cancelPaste();
    if (take?.type === "broadcast.begin" && !signal.aborted && !focused && !world().needsSnapshot) {
      const kept: RoamTarget[] = [];
      for (const t of take.targets) {
        if (t.sending || validRoamTarget(t, false, true)) kept.push(t);
        else {
          t.submitter?.dispose();
          t.submitter = undefined;
        }
      }
      take.targets = kept;
    }
    if (take && !valid(take)) {
      if (take.type === "talk.begin" || take.type === "broadcast.begin" || take.processing) send({ type: "voice.end", clip_id: take.clip_id,
        error: (take.type === "talk.begin" || take.type === "broadcast.begin") ? changed : "Terminal changed. Check the prompt." });
      cancel();
    }
    speech.sync();
  }
  signal.addEventListener("abort", () => { cancelPaste(); cancel(); speech.stop(); }, { once: true });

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
    speech.stop();
    scope?.abort();
    cancelPaste();
    cancel();
    focused = key ?? "";
    if (!key) return;
    scope = new AbortController();
    void watch(AbortSignal.any([signal, scope.signal]));
  }

  function action(msg: DeskAction) {
    switch (msg.type) {
      case "image.begin": {
        if (clips.has(msg.clip_id)) return;
        clips.add(msg.clip_id);
        if (!paste && !take && valid(msg)) {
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
      case "voice.cancel":
        if (!focused) speech.stop();
        return cancel();
      case "talk.begin": {
        if (focused || clips.has(msg.clip_id)) return;
        clips.add(msg.clip_id);
        cancel();
        const agent = world().agents[msg.agent_key];
        const next: (Take & Talk) | undefined = agent && { ...msg, agent, liveKey: agent.key, unbound: !agent.target, processing: false };
        if (!next || !valid(next) || !voice || voice.reason) {
          return send({ type: "voice.end", clip_id: msg.clip_id, error: voice?.reason || changed });
        }
        speech.stop();
        take = next;
        // Warm STT, TTS and the submit socket while the player talks.
        voice.wake();
        preconnect();
        next.submitter = prepareSubmit(transport, next.agent.machineId, next.agent.paneId, next.agent.target ?? undefined);
        if (next.voice) engine.wake(next.voice);
        return;
      }
      case "broadcast.begin": {
        if (focused || clips.has(msg.clip_id)) return;
        clips.add(msg.clip_id);
        cancel();
        speech.stop();
        if (!voice || voice.reason) {
          return send({ type: "voice.end", clip_id: msg.clip_id, error: voice?.reason || changed });
        }
        const targets: RoamTarget[] = [];
        for (const entry of msg.targets) {
          const agent = world().agents[entry.agent_key];
          const candidate: RoamTarget | undefined = agent && {
            agent_key: entry.agent_key, stamp: entry.stamp, agent, liveKey: agent.key, unbound: !agent.target,
          };
          if (candidate && !signal.aborted && !world().needsSnapshot && validRoamTarget(candidate, false, true)) {
            targets.push(candidate);
          }
        }
        if (!targets.length) {
          return send({ type: "voice.end", clip_id: msg.clip_id, error: "No available agents." });
        }
        voice.wake();
        preconnect();
        for (const t of targets) {
          t.submitter = prepareSubmit(transport, t.agent.machineId, t.agent.paneId, t.agent.target ?? undefined);
        }
        take = { type: "broadcast.begin", clip_id: msg.clip_id, targets, total: msg.targets.length, processing: false };
        return;
      }
      case "broadcast.drop": {
        if (take?.type === "broadcast.begin" && !take.processing && take.clip_id === msg.clip_id) {
          const kept: RoamTarget[] = [];
          for (const t of take.targets) {
            if (t.agent_key !== msg.agent_key && t.liveKey !== msg.agent_key) kept.push(t);
            else {
              t.submitter?.dispose();
              t.submitter = undefined;
            }
          }
          if (kept.length !== take.targets.length) {
            take.targets = kept;
            if (!take.targets.length) cancel();
          }
        }
        return;
      }
      case "voice.begin": {
        const { clip_id, agent_key, input_id } = msg;
        if (clips.has(clip_id)) return;
        clips.add(clip_id);
        cancel();
        const next: Take = { type: msg.type, clip_id, agent_key, input_id, processing: false };
        if (!paste && valid(next)) {
          voice?.wake();
          preconnect();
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
        if (bound.type === "broadcast.begin") {
          void voice.take(msg.id, msg.wav, (text, owner) => submitBroadcast(bound, text, owner))
            .finally(() => {
              disposeTake(bound);
              if (take === bound) take = undefined;
            });
          return;
        }
        // Without a spoken reply the first check is also the final one: never move it earlier.
        const prepare = bound.type === "talk.begin" && bound.voice
          ? async (owner: AbortSignal) => {
            const result = await verify(bound, deliveryDeadline(owner));
            return result.error ? undefined : result.pane;
          }
          : undefined;
        void voice.take(msg.id, msg.wav, async (text, owner, prepared) => bound.type === "talk.begin" ? submit(bound, text, owner, prepared)
          : take === bound && valid(bound) && terminal.insert(bound.agent_key, bound.input_id, text, owner), prepare)
          .finally(() => {
            disposeTake(bound);
            if (take === bound) take = undefined;
          });
        return;
      }
      case "speech.preview":
        speech.stop();
        return sample.action(msg);
      case "speech.stop": return sample.action(msg);
      case "speech.replay": {
        if (focused) return;
        cancel();
        const agent = world().agents[msg.agent_key];
        const machine = agent && world().machines[agent.machineId];
        if (world().needsSnapshot || !agent || agent.freshness !== "live" || agent.previewStamp !== msg.stamp ||
            !agent.agentKind?.trim() || agent.refusal || !agent.capabilities.speak ||
            !machine || machine.freshness !== "live" || !machine.speech) {
          return speech.unavailable(msg.agent_key, msg.confirm_id);
        }
        speech.replay({ agent_key: msg.agent_key, confirm_id: msg.confirm_id, voice: msg.voice }, agent);
        return;
      }
      case "terminal.key":
        // A racing Enter must neither submit the insertion nor queue behind it.
        if (take || paste) return;
        break;
    }
    terminal.action(msg);
  }
  return { focus, action, sync, notify: speech.notify, speechWatch: speech.activeWatch, get enabled() { return !!voice && !voice.reason; }, get missing() { return voice?.missing; } };
}
