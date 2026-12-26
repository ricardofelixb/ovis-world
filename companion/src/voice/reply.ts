import { setTimeout as delay } from "node:timers/promises";
import type { ActivityKind, WatchTarget } from "../ovis/activity";
import { startsExchange, verifiedPreview, type CachedConversation, type PreviewShared, type SpeechCandidate, type TalkVerify, type VerifiedPane } from "../ovis/preview";
import { createOvisClient, type HttpTransportOptions } from "../ovis/sdk";
import type { ConversationResponse } from "../ovis/protocol";
import type { AgentRecord, WorldModel } from "../model";
import type { DeskAction, Send } from "../ipc/server";
import type { SpeechEngine } from "./engine";
import { speechChunks, speechText, wavFormat, type SpeechVoice } from "./speech";

type Preview = Extract<DeskAction, { type: "speech.preview" }>;
type Reply = { agent_key: string; confirm_id: string; voice: SpeechVoice };
type Baseline = NonNullable<Awaited<ReturnType<typeof verifiedPreview>>>;
type Turn = {
  request: Reply; agent: AgentRecord; prompt: string; base?: Baseline; startedAt: number; lastCheck?: AgentRecord;
  sending: boolean; unbound: boolean; promoted: boolean; spoken: boolean;
  // Reads for the early answer until `early` starts to play. `said` holds the words that played.
  poll?: AbortController; early?: Promise<unknown>; earlyPending: boolean; said: string;
  dirty: boolean; dirtyKind?: ActivityKind; wake?: (kind: ActivityKind) => void;
};
const LOCAL_CACHE_MAX = 64;
const EARLY_DELTA_FLOOR_MS = 250;
const COMPLETE_DELTA_FLOOR_MS = 180;
const MAX_COMPLETE_PUSH_READS = 8;
let nextId = 0;

type SpeechSink = { id: number; binary: (p: Buffer) => void; onStart: () => void };
type SpeculativeSpeech = {
  text: string;
  voice: SpeechVoice;
  release: (id: number, binary: (p: Buffer) => void, onStart: () => void) => Promise<void>;
  abort: () => void;
};

// Buffers synthesized PCM locally until `release` attaches an authorized sink, then streams live.
function startSpeech(engine: SpeechEngine, signal: AbortSignal, voice: SpeechVoice, text: string, maxBytes: number, deadlineMs: number): SpeculativeSpeech {
  const cancel = new AbortController();
  const runSignal = AbortSignal.any([signal, cancel.signal, AbortSignal.timeout(deadlineMs)]);
  let sink: SpeechSink | undefined;
  let started = false, failed = false, aborted = false, seq = 0;
  let buffered: Buffer[] = [];
  function emit(target: SpeechSink, src: Buffer, offset: number, count: number) {
    const packet = Buffer.alloc(16 + count);
    packet.writeUInt32LE(1); packet.writeUInt32LE(target.id, 4); packet.writeUInt32LE(seq++, 8); packet.writeUInt32LE(2, 12);
    src.copy(packet, 16, offset, offset + count);
    target.binary(packet);
  }
  const done = (async () => {
    try {
      let held: Buffer = Buffer.alloc(0), total = 0, produced = 0;
      for await (const bytes of engine.speak(text, voice, runSignal)) {
        runSignal.throwIfAborted();
        held = held.length ? Buffer.concat([held, bytes]) : (Buffer.isBuffer(bytes) ? bytes : Buffer.from(bytes));
        if (!started) {
          const format = wavFormat(held);
          if (!format) {
            if (held.length > 65536) throw Error();
            continue;
          }
          if (format.channels !== 1 || format.rate !== 24000) throw Error();
          started = true;
          held = held.subarray(format.start);
          if (sink) sink.onStart();
        }
        while (held.length >= 2) {
          runSignal.throwIfAborted();
          const count = Math.min(16384, held.length & ~1);
          total += count;
          if (total > maxBytes) throw Error();
          produced++;
          if (sink) emit(sink, held, 0, count);
          else buffered.push(Buffer.from(held.subarray(0, count)));
          held = held.subarray(count);
        }
      }
      if (!produced || held.length) throw Error();
    } catch (error) {
      failed = true;
      buffered.length = 0;
      throw error;
    }
  })();
  done.catch(() => {});
  return {
    text,
    voice,
    release(id, binary, onStart) {
      if (aborted || signal.aborted) return Promise.reject(signal.reason ?? new Error("aborted"));
      if (failed || runSignal.aborted) {
        buffered.length = 0;
        return failed ? done : Promise.reject(runSignal.reason ?? new Error("aborted"));
      }
      sink = { id, binary, onStart };
      if (started) {
        sink.onStart();
        const items = buffered;
        buffered = [];
        for (const chunk of items) {
          if (aborted || runSignal.aborted) return Promise.reject(runSignal.reason ?? new Error("aborted"));
          emit(sink, chunk, 0, chunk.length);
        }
      }
      return done;
    },
    abort() {
      if (aborted) return;
      aborted = true;
      buffered.length = 0;
      cancel.abort();
    },
  };
}

const normalizedPrompt = (text: string) => text.trim().replace(/\s+/gu, " ");

function promptTurn(page: ConversationResponse | undefined, prompt: string) {
  return page?.turns.findLastIndex(turn => turn.role === "user" &&
    normalizedPrompt(turn.parts.map(part => part.kind === "text" ? part.text : "").join("\n")) === prompt) ?? -1;
}

// These readers record a text only once it is whole. Others can stream into
// it, so there it is complete only with a phase or something recorded after it.
const wholeTexts = new Set(["claude", "codex", "pi", "omp", "omo", "gjc", "cmd", "copilot", "muse"].map(reader => `${reader}-transcript`));

// The agent's complete, speakable texts in these turns, oldest first. Claude's
// commentary is its thinking. A settled turn has no text still being written.
function spokenTexts(source: string, turns: ConversationResponse["turns"], settled = false) {
  const parts = turns.flatMap(turn => turn.role === "assistant" ? turn.parts : []);
  return parts.flatMap((part, i) => {
    if (part.kind !== "text" || part.failed || (part.phase === "commentary" && source === "claude-transcript")) return [];
    const text = speechText(part.text);
    return text && (settled || part.phase || i + 1 < parts.length || wholeTexts.has(source)) ? [text] : [];
  });
}

// The first words recorded after the prompt.
const earlyAnswer = (page: ConversationResponse, asked: number) => spokenTexts(page.source, page.turns.slice(asked + 1))[0];

// The newest words of the current turn. A Stopped divider ends that turn, it
// doesn't start one. While a working agent has written nothing in it, its last
// words are from the turn before, if this read holds it.
function newestText({ source, turns }: ConversationResponse, settled: boolean) {
  const start = Math.max(0, turns.findLastIndex(turn => startsExchange(turn) &&
    !turn.parts.some(part => part.kind === "notice" && part.source === "stopped")));
  return spokenTexts(source, turns.slice(start), settled).at(-1) ??
    (settled ? undefined : spokenTexts(source, turns.slice(0, start), true).at(-1));
}

// What is left of the final message after the words already spoken. A sentence
// can go on in the final, so ignore symbols and the punctuation that ends a word.
function unsaid(text: string, said: string) {
  const word = /[^\s—]*[\p{L}\p{N}][^\s—]*/gu, bare = (value: string) => value.replace(/[.,;:!?…"'”’)\]]+$/u, "");
  for (const spoken of said.match(word) ?? []) {
    if (bare(word.exec(text)?.[0] ?? "") !== bare(spoken)) return text;
  }
  const rest = text.slice(word.lastIndex).replace(/^[\s—]+/u, "");
  return /[\p{L}\p{N}]/u.test(rest) ? rest : "";
}

// An early answer promises more: the final message, or an empty frame that ends the take.
// Until then an empty frame with more says that its last sentence was sent.
function player(engine: SpeechEngine, send: Send, binary: (p: Buffer) => void) {
  return async function play(request: Preview | Reply, speech: string, signal: AbortSignal, early?: Turn, spec?: SpeculativeSpeech): Promise<boolean> {
    const preview = "type" in request;
    const chunks = preview ? [speech] : speechChunks(speech).map(chunk => chunk.toWellFormed());
    if (!chunks.length) {
      spec?.abort();
      return false;
    }
    let pre = spec && !preview && spec.text === chunks[0] && spec.voice === request.voice ? spec : undefined;
    if (spec && !pre) spec.abort();
    try {
      for (let i = 0; i < chunks.length && !signal.aborted; i++) {
        const text = chunks[i]!;
        const more = !!early || i + 1 < chunks.length;
        const frame = { confirm_id: request.confirm_id, sentence_id: ++nextId,
          ...preview ? { type: "speech.preview.audio" } : { type: "voice.reply.text", agent_key: request.agent_key, text, more } };
        let error = "", started = false;
        try {
          const onStart = () => { started = true; send({ ...frame, final: false }); };
          if (i === 0 && pre) {
            const pending = pre;
            pre = undefined;
            await pending.release(frame.sentence_id, binary, onStart);
          } else {
            const stream = startSpeech(engine, signal, request.voice, text, 48000 * (preview ? 8 : 120), preview ? 8000 : 30000);
            await stream.release(frame.sentence_id, binary, onStart);
          }
        } catch { error = "Voice unavailable"; }
        if (signal.aborted) return true;
        // The final message can still play after a failed early answer.
        if (!early || !error) send({ ...frame, final: true, error });
        else if (started) send({ ...frame, final: true, error: "" });
        if (error) return true;
        if (early) early.said += ` ${text}`;
      }
      return true;
    } finally {
      pre?.abort();
    }
  };
}

// Plays one sample at a time. It needs only the engine, not an Ovis host.
export function voicePreview(engine: SpeechEngine, owner: AbortSignal, send: Send, binary: (p: Buffer) => void) {
  const play = player(engine, send, binary);
  let sample: AbortController | undefined;
  function stop() {
    sample?.abort();
    sample = undefined;
  }
  function action(msg: DeskAction) {
    if (msg.type === "speech.stop") stop();
    if (msg.type !== "speech.preview") return;
    stop();
    sample = new AbortController();
    void play(msg, "Here is how I sound.", AbortSignal.any([owner, sample.signal]));
  }
  return { action, stop };
}

export function speechChannel(config: HttpTransportOptions, world: () => WorldModel, owner: AbortSignal,
  send: Send, binary: (p: Buffer) => void, engine: SpeechEngine, sample: ReturnType<typeof voicePreview>,
  shared?: PreviewShared, onWatchChange?: () => void, preconnect?: () => void) {
  const client = createOvisClient({ ...config, fapMode: "read" });
  const localCache = shared ? undefined : new Map<string, CachedConversation>();
  const cache = shared?.cache ?? localCache!;
  const remember = shared?.remember ?? ((key: string, entry: CachedConversation) => {
    cache.delete(key);
    cache.set(key, entry);
    if (cache.size > LOCAL_CACHE_MAX) cache.delete(cache.keys().next().value!);
  });
  owner.addEventListener("abort", () => {
    localCache?.clear();
    void client.close();
  }, { once: true });
  const play = player(engine, send, binary);
  const supported = () => !world().needsSnapshot && engine.installed();
  let active: AbortController | undefined;
  let completing = false;
  let turn: Turn | undefined;
  let replaying: AgentRecord | undefined;
  let lastWatchKey = "";
  function activeWatch(): WatchTarget | undefined {
    if (!turn || turn.spoken || !turn.base || !turn.lastCheck) return undefined;
    return { machineId: turn.agent.machineId, paneId: turn.agent.paneId, key: turn.agent.key };
  }
  function notifyWatch() {
    const next = activeWatch();
    const id = next ? `${next.machineId}:${next.paneId}:${next.key}` : "";
    if (id === lastWatchKey) return;
    lastWatchKey = id;
    onWatchChange?.();
  }
  function interrupt() {
    active?.abort();
    active = undefined;
    completing = false;
    replaying = undefined;
  }
  function stop() {
    interrupt();
    turn?.poll?.abort();
    turn = undefined;
    notifyWatch();
  }
  function start() {
    interrupt();
    active = new AbortController();
    return AbortSignal.any([owner, active.signal]);
  }
  const read = (agent: AgentRecord, signal: AbortSignal, confirmingVisible = false, talkVerify?: TalkVerify) =>
    verifiedPreview(client, world, agent, AbortSignal.any([signal, AbortSignal.timeout(5000)]), "talk", confirmingVisible,
      cache, remember, shared?.loadPassive, shared?.nextSnapshotSeq, talkVerify);
  function endReply(agent_key: string, confirm_id: string, error: string, more = false) {
    send({ type: "voice.reply.text", agent_key, confirm_id, sentence_id: ++nextId, text: "", final: true, more, error });
  }
  function unavailable(agent_key: string, confirm_id: string) {
    endReply(agent_key, confirm_id, "Voice unavailable");
  }
  function notify(agentKey: string, kind: ActivityKind = "changed") {
    if (!turn || turn.agent.key !== agentKey || turn.spoken) return;
    turn.dirty = true;
    if (kind !== "delta" || !turn.dirtyKind) turn.dirtyKind = kind;
    turn.wake?.(kind);
  }
  // Sleeps up to `ms` while waking immediately on conversation-changed / reconnect,
  // and after a short coalescing floor on streaming conversation-delta bursts.
  function waitWake(armed: Turn, ms: number, signal: AbortSignal, lastReadAt: number, deltaFloorMs: number): Promise<boolean> {
    if (signal.aborted) return Promise.resolve(false);
    const floorLeft = () => Math.max(0, lastReadAt + deltaFloorMs - performance.now());
    let pendingDelta = false;
    if (armed.dirty) {
      const kind = armed.dirtyKind ?? "changed";
      armed.dirty = false;
      armed.dirtyKind = undefined;
      if (kind !== "delta" || floorLeft() === 0) return Promise.resolve(true);
      pendingDelta = true;
    }
    const deadline = performance.now() + ms;
    return new Promise<boolean>(resolve => {
      let settled = false;
      let deltaTimer: ReturnType<typeof setTimeout> | undefined;
      const finish = (woke: boolean) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        clearTimeout(deltaTimer);
        signal.removeEventListener("abort", onAbort);
        if (armed.wake === onWake) armed.wake = undefined;
        resolve(woke);
      };
      const scheduleDelta = () => {
        const wait = floorLeft();
        if (wait === 0) return finish(true);
        if (!deltaTimer && performance.now() + wait < deadline) {
          deltaTimer = setTimeout(() => finish(true), wait);
        }
      };
      const onAbort = () => finish(false);
      const onWake = (kind: ActivityKind) => {
        armed.dirty = false;
        armed.dirtyKind = undefined;
        if (kind !== "delta") return finish(true);
        scheduleDelta();
      };
      const timer = setTimeout(() => finish(false), ms);
      armed.wake = onWake;
      signal.addEventListener("abort", onAbort, { once: true });
      if (pendingDelta) scheduleDelta();
    });
  }
  const sameConversation = ({ promoted }: Turn, base: Baseline, result: SpeechCandidate) => !base.conversation || base.awaitingHistory ||
    (promoted ? result.transcript === base.transcript : result.conversation === base.conversation);
  // A newly readable transcript needs time evidence. Host time minus the local
  // elapsed time is a lower bound on when we sent, even across different clocks.
  function sentSince({ startedAt }: Turn, base: Baseline, result: SpeechCandidate, recorded?: string | null) {
    const start = Date.parse(result.serverTime ?? "") - (result.receivedAt - startedAt);
    const time = Date.parse(recorded ?? "") + (recorded && /T\d\d:\d\d:\d\dZ$/.test(recorded) ? 999 : 0);
    if ((base.awaitingHistory || base.visible) && (!result.conversation || !(time + 1500 >= start))) return false;
    return !(time + 1500 < start);
  }
  // The spoken message in this page, never an older copy of it.
  function sentPrompt(armed: Turn, base: Baseline, result: SpeechCandidate) {
    const at = promptTurn(result.page, armed.prompt), asked = result.page?.turns[at];
    const before = base.page?.turns[promptTurn(base.page, armed.prompt)];
    return asked && before?.ts !== asked.ts && sentSince(armed, base, result, asked.ts) ? at : -1;
  }
  function earlyText(armed: Turn, base: Baseline, result: SpeechCandidate) {
    if (!result.page || !sameConversation(armed, base, result)) return;
    const at = sentPrompt(armed, base, result);
    return at < 0 ? undefined : earlyAnswer(result.page, at);
  }
  function finalAnswer(armed: Turn, base: Baseline, result: SpeechCandidate, previousCandidate?: string) {
    if (!sameConversation(armed, base, result) || (result.visible && !base.visible)) return;
    const answer = result.answer;
    if (!answer || answer.id === base.answer?.id) return;
    const answerPrompt = answer.prompt ? normalizedPrompt(answer.prompt) : "";
    if (answerPrompt && (answerPrompt !== armed.prompt ||
        (answer.promptTime && answer.promptTime === base.answer?.promptTime && normalizedPrompt(base.answer.prompt ?? "") === armed.prompt))) return;
    if (!result.visible && !sentSince(armed, base, result, answer.promptTime)) return;
    if (result.visible && !answer.completedFooter && answer.id !== previousCandidate) return;
    return answer;
  }
  function replayText(agent: AgentRecord, result: Pick<SpeechCandidate, "answer" | "page">) {
    const { answer, page } = result;
    const settled = ["idle", "done"].includes(agent.attention) && page?.activity !== "thinking" && page?.activity !== "working";
    // Without a transcript, only a verified visible answer can play.
    return !page || (settled && answer) ? speechText(answer?.text ?? "") : newestText(page, settled) ?? "";
  }
  function speculateFirst(signal: AbortSignal, voice: SpeechVoice, text: string | undefined) {
    const chunk = text ? speechChunks(text)[0]?.toWellFormed() : undefined;
    return chunk && !signal.aborted ? startSpeech(engine, signal, voice, chunk, 48000 * 120, 30000) : undefined;
  }
  // Without a transcript, Codex's completion footer below the spoken message shows that its work ended.
  // An older copy of the message that was still being worked on could end the same way.
  function endedOnScreen({ prompt }: Turn, { exchange: before }: Baseline, { exchange: now }: Baseline) {
    if (!now?.ended || normalizedPrompt(now.prompt) !== prompt) return false;
    return !before || normalizedPrompt(before.prompt) !== prompt || (before.ended && before.id !== now.id);
  }
  // Wake immediately on detached conversation-watch hints, falling back to timed polling on hosts without them.
  async function answerEarly(armed: Turn, base: Baseline) {
    const signal = AbortSignal.any([owner, (armed.poll = new AbortController()).signal]);
    let prevPane: VerifiedPane | undefined;
    let checkedEtag = base.etag;
    let lastReadAt = 0;
    for (let wait = 1000; !armed.early; wait = Math.min(wait + 500, 3000)) {
      await waitWake(armed, wait, signal, lastReadAt, EARLY_DELTA_FLOOR_MS);
      if (signal.aborted) return;
      armed.dirty = false;
      armed.dirtyKind = undefined;
      lastReadAt = performance.now();
      const usedPrev = !!prevPane;
      let spec: SpeculativeSpeech | undefined;
      const onCandidate = (cand: SpeechCandidate) => {
        spec?.abort();
        spec = speculateFirst(signal, armed.request.voice, earlyText(armed, base, cand));
      };
      try {
        let result = await read(armed.agent, signal, false, prevPane ? { before: prevPane, onCandidate } : { onCandidate });
        if (!result && usedPrev && !signal.aborted) {
          spec?.abort();
          spec = undefined;
          prevPane = undefined;
          result = await read(armed.agent, signal, false, { onCandidate });
        }
        if (signal.aborted) return;
        if (!result?.page) {
          prevPane = undefined;
          continue;
        }
        prevPane = result.verifiedPane;
        if (result.notModified && result.etag && result.etag === checkedEtag) continue;
        checkedEtag = result.etag;
        if (!sameConversation(armed, base, result)) return;
        const answer = earlyText(armed, base, result);
        if (answer) {
          engine.wake(armed.request.voice);
          armed.earlyPending = true;
          const claimed = spec;
          spec = undefined;
          armed.early = play(armed.request, answer, signal, armed, claimed).then(() => {
            if (!signal.aborted) endReply(armed.request.agent_key, armed.request.confirm_id, "", true);
          }).finally(() => { armed.earlyPending = false; });
        }
      } finally {
        spec?.abort();
      }
    }
  }
  async function complete(base: Baseline, signal: AbortSignal, ended: boolean) {
    completing = true;
    const currentTurn = turn;
    if (currentTurn) engine.wake(currentTurn.request.voice);
    preconnect?.();
    try {
      // Without a completed footer, confirm the visible answer after Codex settles.
      const settle = performance.now() + 2000;
      let nextVisible = 0;
      let visible = base.visible;
      let candidate: string | undefined;
      let sawHistory = false;
      // Once the agent took this message, the end of its work ends the take.
      let taken = false;
      let prevPane: VerifiedPane | undefined;
      let pushReads = 0;
      let lastReadAt = 0;
      async function probe(): Promise<"spoken" | "stop" | "continue"> {
        if (signal.aborted || !turn || turn !== currentTurn) return "spoken";
        turn.dirty = false;
        turn.dirtyKind = undefined;
        lastReadAt = performance.now();
        const usedPrev = !visible && !!prevPane;
        let spec: SpeculativeSpeech | undefined;
        const onCandidate = (cand: SpeechCandidate) => {
          spec?.abort();
          spec = undefined;
          if (signal.aborted || !turn || turn !== currentTurn || turn.earlyPending) return;
          const answer = finalAnswer(turn, base, cand, candidate);
          if (!answer) return;
          spec = speculateFirst(signal, turn.request.voice, unsaid(speechText(answer.text), turn.said));
        };
        try {
          let result = await read(turn.agent, signal, visible, usedPrev ? { before: prevPane, onCandidate } : { onCandidate });
          if (!result && usedPrev && !signal.aborted && turn === currentTurn) {
            spec?.abort();
            spec = undefined;
            prevPane = undefined;
            result = await read(turn.agent, signal, visible, { onCandidate });
          }
          if (signal.aborted || !turn || turn !== currentTurn) return "spoken";
          if (!result) {
            prevPane = undefined;
            return "continue";
          }
          prevPane = result.visible ? undefined : result.verifiedPane;
          sawHistory ||= !result.awaitingHistory;
          if (!sameConversation(turn, base, result) || (result.visible && !base.visible)) return "stop";
          taken ||= ended && (sentPrompt(turn, base, result) >= 0 || endedOnScreen(turn, base, result));
          visible = result.visible;
          const previous = candidate;
          candidate = result.answer?.id;
          const answer = finalAnswer(turn, base, result, previous);
          if (!answer) return "continue";
          turn.spoken = true;
          notifyWatch();
          await turn.early;
          if (signal.aborted || !turn || turn !== currentTurn) return "spoken";
          const rest = unsaid(speechText(answer.text), turn.said);
          if (rest) {
            const claimed = spec;
            spec = undefined;
            await play(turn.request, rest, signal, undefined, claimed);
            return "spoken";
          }
          // Nothing new to say so far. A later final can still be on its way.
          turn.spoken = false;
          notifyWatch();
          taken = true;
          return "continue";
        } finally {
          spec?.abort();
        }
      }
      outer: for (const backoff of [0, 100, 250, 500, 1000, 1500, 1500]) {
        if (visible) {
          const wait = Math.max(0, nextVisible - performance.now());
          if (wait) await delay(wait, undefined, { signal }).catch(() => {});
          if (signal.aborted || !turn) return;
          // Start immediately. Count time spent verifying toward the next poll.
          nextVisible = Math.max(settle, performance.now() + 250);
          const outcome = await probe();
          if (outcome === "spoken") return;
          if (outcome === "stop") break outer;
          continue;
        }
        const stepDeadline = performance.now() + backoff;
        for (;;) {
          const left = Math.max(0, stepDeadline - performance.now());
          if (left > 0) {
            if (!turn) return;
            if (pushReads >= MAX_COMPLETE_PUSH_READS) {
              await delay(left, undefined, { signal }).catch(() => {});
            } else {
              const woke = await waitWake(turn, left, signal, lastReadAt, COMPLETE_DELTA_FLOOR_MS);
              if (signal.aborted || !turn) return;
              if (woke) {
                pushReads++;
                const outcome = await probe();
                if (outcome === "spoken") return;
                if (outcome === "stop") break outer;
                if (visible) continue outer;
                continue;
              }
            }
          }
          if (signal.aborted || !turn) return;
          nextVisible = Math.max(settle, performance.now() + 250);
          const outcome = await probe();
          if (outcome === "spoken") return;
          if (outcome === "stop") break outer;
          break;
        }
      }
      await turn?.early;
      if (!signal.aborted && turn && (turn.early || taken)) {
        const { request: { agent_key, confirm_id }, early, said } = turn;
        stop();
        return endReply(agent_key, confirm_id, early && !said ? "Voice unavailable" : "");
      }
      if (!signal.aborted && turn && base.awaitingHistory && !sawHistory) {
        const { agent_key, confirm_id } = turn.request;
        stop();
        unavailable(agent_key, confirm_id);
      }
    } finally {
      if (!signal.aborted) completing = false;
    }
  }
  function sync() {
    if (!supported()) return stop();
    if (replaying) {
      const live = world().agents[replaying.key];
      if (!live || live.freshness !== "live" || live.refusal || !live.capabilities.speak ||
          live.previewStamp !== replaying.previewStamp || live.machineId !== replaying.machineId ||
          live.workspaceId !== replaying.workspaceId || live.paneId !== replaying.paneId ||
          live.terminalId !== replaying.terminalId || live.agentKind !== replaying.agentKind ||
          live.target?.binding !== replaying.target?.binding) {
        return stop();
      }
      replaying = live;
    }
    if (!turn) return;
    const { agent: prior, lastCheck: last } = turn;
    const canPromote = turn.sending && turn.unbound && !prior.target;
    const agent = world().agents[prior.key] ?? (canPromote
      ? Object.values(world().agents).find(a => a.freshness === "live" &&
          a.machineId === prior.machineId && a.workspaceId === prior.workspaceId &&
          a.paneId === prior.paneId && a.terminalId === prior.terminalId && a.agentKind === prior.agentKind)
      : undefined);
    if (!agent || agent.terminalId !== prior.terminalId || agent.paneId !== prior.paneId || agent.workspaceId !== prior.workspaceId ||
        agent.machineId !== prior.machineId || agent.agentKind !== prior.agentKind || agent.refusal || !agent.capabilities.speak ||
        agent.freshness !== "live") return stop();
    if (agent.previewStamp !== prior.previewStamp || agent.key !== prior.key) {
      if (!canPromote) return stop();
      turn.unbound = !agent.target;
      turn.promoted = true;
    } else if (agent.target?.binding !== prior.target?.binding) return stop();
    turn.agent = agent;
    notifyWatch();
    if (agent.pendingPrompt || !["working", "idle", "done"].includes(agent.attention)) {
      turn.poll?.abort();
      turn.poll = undefined;
      return interrupt();
    }
    // A fast reply can finish before the host confirms delivery. Don't consume
    // the baseline before that receipt or play twice for the same take.
    if (!last || turn.spoken || !turn.base) return;
    if (agent.attention === "working") {
      interrupt();
      if (!turn.poll) void answerEarly(turn, turn.base);
      return;
    }
    // The work ended. Let an early answer finish, but look for no other.
    if (!turn.early) {
      turn.poll?.abort();
      turn.poll = undefined;
    }
    const newFinish = prior.attention === "working" || last.finish?.id !== agent.finish?.id;
    const changed = newFinish || last.attention !== agent.attention || last.changedAt !== agent.changedAt ||
      last.previewRevision !== agent.previewRevision || last.key !== agent.key || last.previewStamp !== agent.previewStamp;
    if (changed && (!completing || newFinish)) {
      turn.lastCheck = agent;
      void complete(turn.base, start(), newFinish);
    }
  }
  // Read the baseline before the submit so a fast reply can't become it.
  async function talk(request: Reply, agent: AgentRecord, text: string, deadline: AbortSignal, talkVerify?: TalkVerify) {
    if (!supported()) return;
    stop();
    sample.stop();
    const armed: Turn = { request, agent, prompt: normalizedPrompt(text), startedAt: 0,
      sending: false, unbound: !agent.target, promoted: false, spoken: false, earlyPending: false, said: "", dirty: false };
    turn = armed;
    const signal = AbortSignal.any([start(), deadline]);
    const base = await read(agent, signal, false, talkVerify);
    if (turn !== armed) return;
    if (!base || signal.aborted) return stop();
    armed.base = base;
    return {
      dispatching() {
        if (turn === armed) armed.sending = true;
      },
      finish(submitted?: { agent: AgentRecord; startedAt: number }) {
        if (turn !== armed) return false;
        if (!submitted || deadline.aborted) {
          stop();
          return false;
        }
        armed.sending = true;
        armed.lastCheck = submitted.agent;
        armed.startedAt = submitted.startedAt;
        notifyWatch();
        sync();
        return turn === armed;
      },
    };
  }
  function replay(request: Reply, agent: AgentRecord) {
    if (!supported()) {
      unavailable(request.agent_key, request.confirm_id);
      return;
    }
    stop();
    sample.stop();
    // Overlap engine startup and TLS preconnect with the conversation read.
    engine.wake(request.voice);
    preconnect?.();
    const signal = start();
    replaying = agent;
    void (async () => {
      let spec: SpeculativeSpeech | undefined;
      try {
        const result = await read(agent, signal, false, {
          onCandidate: cand => {
            spec?.abort();
            spec = speculateFirst(signal, request.voice, replayText(agent, cand));
          },
        });
        if (signal.aborted) return;
        if (!result) {
          stop();
          unavailable(request.agent_key, request.confirm_id);
          return;
        }
        const text = replayText(agent, result);
        if (!text) {
          stop();
          endReply(request.agent_key, request.confirm_id, "No reply to play.");
          return;
        }
        const claimed = spec;
        spec = undefined;
        if (!(await play(request, text, signal, undefined, claimed))) {
          if (!signal.aborted) {
            stop();
            endReply(request.agent_key, request.confirm_id, "No reply to play.");
          }
          return;
        }
        if (!signal.aborted) replaying = undefined;
      } finally {
        spec?.abort();
      }
    })();
  }
  return { stop, replay, sync, talk, unavailable, notify, activeWatch };
}
