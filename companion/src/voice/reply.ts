import { setTimeout as delay } from "node:timers/promises";
import { speechChunks, speechText, wavFormat, type SpeechVoice } from "../ovis/extensions/speech";
import { startsExchange, verifiedPreview, type CachedConversation, type TalkVerify } from "../ovis/preview";
import { createOvisClient, type HttpTransportOptions, type OvisTransport } from "../ovis/sdk";
import type { ConversationResponse } from "../ovis/protocol";
import type { AgentRecord, WorldModel } from "../model";
import type { DeskAction, Send } from "../ipc/server";

type Preview = Extract<DeskAction, { type: "speech.preview" }>;
type Reply = { agent_key: string; confirm_id: string; voice: SpeechVoice };
type Baseline = NonNullable<Awaited<ReturnType<typeof verifiedPreview>>>;
type Turn = {
  request: Reply; agent: AgentRecord; prompt: string; base?: Baseline; startedAt: number; lastCheck?: AgentRecord;
  sending: boolean; unbound: boolean; promoted: boolean; spoken: boolean;
  // Reads for the early answer until `early` starts to play. `said` holds the words that played.
  poll?: AbortController; early?: Promise<unknown>; said: string;
};
let nextId = 0;

async function speak(host: OvisTransport, signal: AbortSignal, voice: SpeechVoice, text: string, id: number,
  binary: (p: Buffer) => void, onStart: () => void, maxBytes: number) {
  const response = await host.fetch("/api/speech", { method: "POST", signal,
    headers: { "content-type": "application/json" }, body: JSON.stringify({ text, voice }) });
  if (!response.ok || !response.body) {
    void response.body?.cancel();
    throw Error();
  }
  let held = Buffer.alloc(0), started = false, seq = 0, total = 0;
  for await (const bytes of response.body) {
    signal.throwIfAborted();
    held = Buffer.concat([held, bytes]);
    if (!started) {
      const format = wavFormat(held);
      if (!format) {
        if (held.length > 65536) throw Error();
        continue;
      }
      if (format.channels !== 1 || format.rate !== 24000) throw Error();
      started = true;
      held = held.subarray(format.start);
      onStart();
    }
    while (held.length >= 2) {
      const count = Math.min(16384, held.length & ~1);
      total += count;
      if (total > maxBytes) throw Error();
      const packet = Buffer.alloc(16 + count);
      packet.writeUInt32LE(1); packet.writeUInt32LE(id, 4); packet.writeUInt32LE(seq++, 8); packet.writeUInt32LE(2, 12);
      held.copy(packet, 16, 0, count);
      binary(packet);
      held = held.subarray(count);
    }
  }
  if (!seq || held.length) throw Error();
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

export function speechChannel(config: HttpTransportOptions, world: () => WorldModel, owner: AbortSignal,
  send: Send, binary: (p: Buffer) => void) {
  const client = createOvisClient({ ...config, fapMode: "read" });
  owner.addEventListener("abort", () => void client.close(), { once: true });
  const supported = () => !world().needsSnapshot && Object.values(world().machines).some(m => m.speech && m.freshness === "live");
  let active: AbortController | undefined;
  let completing = false;
  let sample: AbortController | undefined;
  let turn: Turn | undefined;
  let replaying: AgentRecord | undefined;
  function interrupt() {
    active?.abort();
    active = undefined;
    completing = false;
    replaying = undefined;
  }
  function stop(channel: "reply" | "preview" | "all" = "all") {
    if (channel !== "reply") {
      sample?.abort();
      sample = undefined;
    }
    if (channel !== "preview") {
      interrupt();
      turn?.poll?.abort();
      turn = undefined;
    }
  }
  function start() {
    interrupt();
    active = new AbortController();
    return AbortSignal.any([owner, active.signal]);
  }
  // An early answer promises more: the final message, or an empty frame that ends the take.
  // Until then an empty frame with more says that its last sentence was sent.
  async function play(request: Preview | Reply, speech: string, signal: AbortSignal, early?: Turn): Promise<boolean> {
    const preview = "type" in request;
    const chunks = preview ? [speech] : speechChunks(speech).map(chunk => chunk.toWellFormed());
    if (!chunks.length) return false;
    for (let i = 0; i < chunks.length && !signal.aborted; i++) {
      const text = chunks[i]!;
      const more = !!early || i + 1 < chunks.length;
      const frame = { confirm_id: request.confirm_id, sentence_id: ++nextId,
        ...preview ? { type: "speech.preview.audio" } : { type: "voice.reply.text", agent_key: request.agent_key, text, more } };
      let error = "", started = false;
      try {
        const deadline = AbortSignal.timeout(preview ? 8000 : 30000);
        await speak(client.transport, AbortSignal.any([signal, deadline]), request.voice, text, frame.sentence_id,
          binary, () => { started = true; send({ ...frame, final: false }); }, 48000 * (preview ? 8 : 120));
      } catch { error = "Voice unavailable"; }
      if (signal.aborted) return true;
      // The final message can still play after a failed early answer.
      if (!early || !error) send({ ...frame, final: true, error });
      else if (started) send({ ...frame, final: true, error: "" });
      if (error) return true;
      if (early) early.said += ` ${text}`;
    }
    return true;
  }
  const read = (agent: AgentRecord, signal: AbortSignal, confirmingVisible = false, talkVerify?: TalkVerify,
    pages?: Map<string, CachedConversation>) => verifiedPreview(client, world, agent,
    AbortSignal.any([signal, AbortSignal.timeout(5000)]), "talk", confirmingVisible, pages,
    pages && ((key, page) => pages.set(key, page)), undefined, undefined, talkVerify);
  function endReply(agent_key: string, confirm_id: string, error: string, more = false) {
    send({ type: "voice.reply.text", agent_key, confirm_id, sentence_id: ++nextId, text: "", final: true, more, error });
  }
  function unavailable(agent_key: string, confirm_id: string) {
    endReply(agent_key, confirm_id, "Voice unavailable");
  }
  const sameConversation = ({ promoted }: Turn, base: Baseline, result: Baseline) => !base.conversation || base.awaitingHistory ||
    (promoted ? result.transcript === base.transcript : result.conversation === base.conversation);
  // A newly readable transcript needs time evidence. Host time minus the local
  // elapsed time is a lower bound on when we sent, even across different clocks.
  function sentSince({ startedAt }: Turn, base: Baseline, result: Baseline, recorded?: string | null) {
    const start = Date.parse(result.serverTime ?? "") - (result.receivedAt - startedAt);
    const time = Date.parse(recorded ?? "") + (recorded && /T\d\d:\d\d:\d\dZ$/.test(recorded) ? 999 : 0);
    if ((base.awaitingHistory || base.visible) && (!result.conversation || !(time + 1500 >= start))) return false;
    return !(time + 1500 < start);
  }
  // The spoken message in this page, never an older copy of it.
  function sentPrompt(armed: Turn, base: Baseline, result: Baseline) {
    const at = promptTurn(result.page, armed.prompt), asked = result.page?.turns[at];
    const before = base.page?.turns[promptTurn(base.page, armed.prompt)];
    return asked && before?.ts !== asked.ts && sentSince(armed, base, result, asked.ts) ? at : -1;
  }
  // Without a transcript, Codex's completion footer below the spoken message shows that its work ended.
  // An older copy of the message that was still being worked on could end the same way.
  function endedOnScreen({ prompt }: Turn, { exchange: before }: Baseline, { exchange: now }: Baseline) {
    if (!now?.ended || normalizedPrompt(now.prompt) !== prompt) return false;
    return !before || normalizedPrompt(before.prompt) !== prompt || (before.ended && before.id !== now.id);
  }
  // World events can miss a transcript change, so read on a timer until the answer or the end of the work.
  async function answerEarly(armed: Turn, base: Baseline) {
    const signal = AbortSignal.any([owner, (armed.poll = new AbortController()).signal]);
    const pages = new Map<string, CachedConversation>();
    for (let wait = 1000; !armed.early; wait = Math.min(wait + 500, 3000)) {
      await delay(wait, undefined, { signal }).catch(() => {});
      if (signal.aborted) return;
      const result = await read(armed.agent, signal, false, undefined, pages);
      if (signal.aborted) return;
      if (!result?.page) continue;
      if (!sameConversation(armed, base, result)) return;
      const at = sentPrompt(armed, base, result), answer = at < 0 ? undefined : earlyAnswer(result.page, at);
      if (answer) armed.early = play(armed.request, answer, signal, armed).then(() => {
        if (!signal.aborted) endReply(armed.request.agent_key, armed.request.confirm_id, "", true);
      });
    }
  }
  async function complete(base: Baseline, signal: AbortSignal, ended: boolean) {
    completing = true;
    try {
      // Without a completed footer, confirm the visible answer after Codex settles.
      const settle = performance.now() + 2000;
      let nextVisible = 0;
      let visible = base.visible;
      let candidate: string | undefined;
      let sawHistory = false;
      // Once the agent took this message, the end of its work ends the take.
      let taken = false;
      for (const backoff of [0, 100, 250, 500, 1000, 1500, 1500]) {
        const wait = visible ? Math.max(0, nextVisible - performance.now()) : backoff;
        if (wait) await delay(wait, undefined, { signal }).catch(() => {});
        if (signal.aborted || !turn) return;
        // Start immediately. Count time spent verifying toward the next poll.
        nextVisible = Math.max(settle, performance.now() + 250);
        const result = await read(turn.agent, signal, visible);
        if (signal.aborted || !turn) return;
        if (!result) continue;
        sawHistory ||= !result.awaitingHistory;
        if (!sameConversation(turn, base, result) || (result.visible && !base.visible)) break;
        taken ||= ended && (sentPrompt(turn, base, result) >= 0 || endedOnScreen(turn, base, result));
        visible = result.visible;
        const answer = result.answer;
        const previous = candidate;
        candidate = answer?.id;
        if (!answer || answer.id === base.answer?.id) continue;
        const answerPrompt = answer.prompt ? normalizedPrompt(answer.prompt) : "";
        if (answerPrompt && (answerPrompt !== turn.prompt ||
            (answer.promptTime && answer.promptTime === base.answer?.promptTime && normalizedPrompt(base.answer.prompt ?? "") === turn.prompt))) continue;
        if (!visible && !sentSince(turn, base, result, answer.promptTime)) continue;
        if (visible && !answer.completedFooter && answer.id !== previous) continue;
        turn.spoken = true;
        await turn.early;
        if (signal.aborted || !turn) return;
        const rest = unsaid(speechText(answer.text), turn.said);
        if (rest) return void await play(turn.request, rest, signal);
        // Nothing new to say so far. A later final can still be on its way.
        turn.spoken = false;
        taken = true;
      }
      await turn?.early;
      if (!signal.aborted && turn && (turn.early || taken)) {
        const { request: { agent_key, confirm_id }, early, said } = turn;
        stop("reply");
        return endReply(agent_key, confirm_id, early && !said ? "Voice unavailable" : "");
      }
      if (!signal.aborted && turn && base.awaitingHistory && !sawHistory) {
        const { agent_key, confirm_id } = turn.request;
        stop("reply");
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
        return stop("reply");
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
        agent.freshness !== "live") return stop("reply");
    if (agent.previewStamp !== prior.previewStamp || agent.key !== prior.key) {
      if (!canPromote) return stop("reply");
      turn.unbound = !agent.target;
      turn.promoted = true;
    } else if (agent.target?.binding !== prior.target?.binding) return stop("reply");
    turn.agent = agent;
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
  function preview(request: Preview) {
    if (!supported()) return;
    stop();
    const current = sample = new AbortController();
    void play(request, "Here is how I sound.", AbortSignal.any([owner, current.signal]))
      .finally(() => { if (sample === current) sample = undefined; });
  }
  // Read the baseline before the submit so a fast reply can't become it.
  async function talk(request: Reply, agent: AgentRecord, text: string, deadline: AbortSignal, talkVerify?: TalkVerify) {
    if (!supported()) return;
    stop();
    const armed: Turn = { request, agent, prompt: normalizedPrompt(text), startedAt: 0,
      sending: false, unbound: !agent.target, promoted: false, spoken: false, said: "" };
    turn = armed;
    const signal = AbortSignal.any([start(), deadline]);
    const base = await read(agent, signal, false, talkVerify);
    if (turn !== armed) return;
    if (!base || signal.aborted) return stop("reply");
    armed.base = base;
    return {
      dispatching() {
        if (turn === armed) armed.sending = true;
      },
      finish(submitted?: { agent: AgentRecord; startedAt: number }) {
        if (turn !== armed) return false;
        if (!submitted || deadline.aborted) {
          stop("reply");
          return false;
        }
        armed.sending = true;
        armed.lastCheck = submitted.agent;
        armed.startedAt = submitted.startedAt;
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
    const signal = start();
    replaying = agent;
    void (async () => {
      const result = await read(agent, signal, false);
      if (signal.aborted) return;
      if (!result) {
        stop("reply");
        unavailable(request.agent_key, request.confirm_id);
        return;
      }
      const { answer, page } = result;
      const settled = ["idle", "done"].includes(agent.attention) && page?.activity !== "thinking" && page?.activity !== "working";
      // Without a transcript, only a verified visible answer can play.
      const text = !page || (settled && answer) ? speechText(answer?.text ?? "") : newestText(page, settled) ?? "";
      if (!text || !(await play(request, text, signal))) {
        if (!signal.aborted) {
          stop("reply");
          endReply(request.agent_key, request.confirm_id, "No reply to play.");
        }
        return;
      }
      if (!signal.aborted) replaying = undefined;
    })();
  }
  return { stop, preview, replay, sync, talk, unavailable };
}
