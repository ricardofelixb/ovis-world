import { setTimeout as delay } from "node:timers/promises";
import { SPEECH_MAX_CHARS, type SpeechVoice } from "../ovis/extensions/speech";
import { verifiedPreview } from "../ovis/preview";
import { createOvisClient, type HttpTransportOptions, type OvisTransport } from "../ovis/sdk";
import type { AgentRecord, WorldModel } from "../model";
import type { DeskAction, Send } from "../ipc/server";

type Request = Extract<DeskAction, { type: "speech.listen" | "speech.preview" }>;
let nextId = 0;

// Pocket streams a RIFF with placeholder lengths. Neither HTTP reads nor
// ancillary chunks need end on a sample boundary.
function dataOffset(b: Buffer) {
  if (b.length < 12) return 0;
  if (b.toString("ascii", 0, 4) !== "RIFF" || b.toString("ascii", 8, 12) !== "WAVE") throw Error();
  let pcm = false;
  for (let i = 12; i + 8 <= b.length;) {
    const kind = b.toString("ascii", i, i + 4), size = b.readUInt32LE(i + 4);
    i += 8;
    if (kind === "data") {
      if (!pcm) throw Error();
      return i;
    }
    if (i + size > b.length) break;
    if (kind === "fmt ") pcm = size >= 16 && b.readUInt16LE(i) === 1 && b.readUInt16LE(i + 2) === 1 &&
      b.readUInt32LE(i + 4) === 24000 && b.readUInt16LE(i + 14) === 16;
    i += size + (size % 2);
  }
  if (b.length > 65536) throw Error();
  return 0;
}

async function speak(host: OvisTransport, signal: AbortSignal, voice: SpeechVoice, text: string, id: number,
  binary: (p: Buffer) => void, onStart: () => void, maxBytes: number) {
  const response = await host.fetch("/api/speech", { method: "POST", signal,
    headers: { "content-type": "application/json" }, body: JSON.stringify({ text, voice }) });
  if (!response.ok || !response.body) {
    void response.body?.cancel();
    throw Error();
  }
  let held = Buffer.alloc(0), start = 0, seq = 0, total = 0;
  for await (const bytes of response.body) {
    signal.throwIfAborted();
    held = Buffer.concat([held, bytes]);
    if (!start) {
      start = dataOffset(held);
      if (!start) continue;
      held = held.subarray(start);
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

function nextSentence(rest: string) {
  const boundary = /[.!?。！？]+[”'"’]*(?=\s|$)/u.exec(rest.slice(0, SPEECH_MAX_CHARS + 1));
  const end = boundary ? boundary.index + boundary[0].length : rest.length;
  if (end > SPEECH_MAX_CHARS) {
    const highSurrogate = /[\uD800-\uDBFF]/.test(rest[SPEECH_MAX_CHARS - 1]!);
    return rest.slice(0, SPEECH_MAX_CHARS - Number(highSurrogate));
  }
  return rest.slice(0, end);
}

export function speechChannel(config: HttpTransportOptions, world: () => WorldModel, owner: AbortSignal,
  send: Send, binary: (p: Buffer) => void) {
  const client = createOvisClient({ ...config, fapMode: "read" });
  owner.addEventListener("abort", () => void client.close(), { once: true });
  const supported = () => !world().needsSnapshot && Object.values(world().machines).some(m => m.speech && m.freshness === "live");
  let active: AbortController | undefined;
  let sample: AbortController | undefined;
  type Read = Awaited<ReturnType<typeof verifiedPreview>>;
  // A standing listener follows one take, not the focused terminal.
  let seat: { request: Extract<Request, { type: "speech.listen" }>; agent: AgentRecord; spoken?: string; paused?: boolean;
    standing?: { prompt: string; base?: Read; startedAt: number; lastCheck?: AgentRecord } } | undefined;
  let checkpoint: Read;
  let workingSince = 0;
  function interrupt() {
    active?.abort();
    active = undefined;
    checkpoint = undefined;
  }
  function input() {
    // While seated and working, active owns the baseline read, not playback.
    if (seat?.standing || seat?.agent.attention !== "working") interrupt();
  }
  function stop(channel: "reply" | "preview" | "all" = "all", pause = false) {
    if (pause && channel === "reply" && active && !seat?.standing && seat?.agent.attention === "working") {
      seat.paused = true;
      return;
    }
    if (channel !== "reply") {
      sample?.abort();
      sample = undefined;
    }
    if (channel !== "preview") {
      interrupt();
      seat = undefined;
    }
  }
  function start() {
    interrupt();
    active = new AbortController();
    return AbortSignal.any([owner, active.signal]);
  }
  async function play(request: Request, rest: string, signal: AbortSignal) {
    while (rest && !signal.aborted) {
      const text = nextSentence(rest);
      rest = rest.slice(text.length);
      const frame = { confirm_id: request.confirm_id, sentence_id: ++nextId,
        ...request.type === "speech.listen" ? { type: "voice.reply.text", agent_key: request.agent_key, text, more: !!rest }
          : { type: "speech.preview.audio" } };
      let error = "";
      try {
        const preview = request.type === "speech.preview";
        const deadline = AbortSignal.timeout(preview ? 8000 : 30000);
        await speak(client.transport, AbortSignal.any([signal, deadline]), request.voice, text, frame.sentence_id,
          binary, () => send({ ...frame, final: false }), 48000 * (preview ? 8 : 120));
      } catch { error = "Voice unavailable"; }
      if (signal.aborted) return;
      send({ ...frame, final: true, error });
      if (error) return;
    }
  }
  const read = (agent: AgentRecord, signal: AbortSignal, standing = false, confirmingVisible = false) => verifiedPreview(client, world, agent,
    AbortSignal.any([signal, AbortSignal.timeout(5000)]), standing ? "talk" : "speech", confirmingVisible);
  function unavailable(agent_key: string, confirm_id: string) {
    send({ type: "voice.reply.text", agent_key, confirm_id, sentence_id: ++nextId, text: "", final: true, error: "Voice unavailable" });
  }
  async function complete(base: Read, signal: AbortSignal, startedAt: number) {
    // Seated Codex commentary can linger for 2.6s after done. Require two
    // matching visible answers, with at least one read after the repaint window.
    const settle = performance.now() + (seat?.standing ? 2000 : 2750);
    let nextVisible = 0;
    let visible = base?.visible;
    let candidate: string | undefined;
    let sawHistory = false;
    for (const backoff of [0, 100, 250, 500, 1000, 1500]) {
      const wait = visible ? Math.max(0, nextVisible - performance.now()) : backoff;
      if (wait) await delay(wait, undefined, { signal }).catch(() => {});
      if (signal.aborted || !seat) return;
      // Start immediately. Count time spent verifying toward the next poll.
      nextVisible = Math.max(settle, performance.now() + 250);
      const result = await read(seat.agent, signal, !!seat.standing, visible);
      if (signal.aborted || !seat) return;
      if (!result) continue;
      if (base?.conversation && !base.awaitingHistory && result.conversation !== base.conversation) return;
      const standing = seat.standing;
      if (standing && result.visible && !base?.visible) return;
      sawHistory ||= !result.awaitingHistory;
      visible = result.visible;
      const answer = result.answer;
      const previous = candidate;
      candidate = answer?.id;
      if (!answer || answer.id === base?.answer?.id || answer.id === seat.spoken) continue;
      if (standing && (normalizedPrompt(answer.prompt ?? "") !== standing.prompt ||
          (answer.promptTime && answer.promptTime === base?.answer?.promptTime && normalizedPrompt(base.answer.prompt ?? "") === standing.prompt))) continue;
      if (!visible) {
        const needsClock = base?.awaitingHistory || base?.visible || (!base && seat.agent.agentKind !== "codex");
        // A newly readable transcript needs time evidence. Host time minus the local
        // elapsed time is a lower bound on when we sent, even across different clocks.
        const recorded = standing ? answer.promptTime : answer.answerTime;
        const start = Date.parse(result.serverTime ?? "") - (result.receivedAt - startedAt);
        const time = Date.parse(recorded ?? "") + (recorded && /T\d\d:\d\d:\d\dZ$/.test(recorded) ? 999 : 0);
        if (needsClock && (!result.conversation || !(time >= start))) continue;
        if (standing && time < start) continue;
      }
      if (visible && answer.id !== previous) continue;
      seat.spoken = answer.id;
      return play(seat.request, answer.text, signal);
    }
    if (!signal.aborted && seat?.standing && base?.awaitingHistory && !sawHistory) {
      const { agent_key, confirm_id } = seat.request;
      stop("reply");
      unavailable(agent_key, confirm_id);
    }
  }
  function sync(agent?: AgentRecord, grant?: string) {
    if (!supported()) return stop();
    if (!seat) return;
    const { agent: prior, request, standing } = seat;
    if (standing) {
      agent = world().agents[request.agent_key];
      grant = request.input_id;
    }
    if (!agent || grant !== request.input_id || agent.key !== request.agent_key || agent.previewStamp !== prior.previewStamp ||
        agent.terminalId !== prior.terminalId || agent.paneId !== prior.paneId || agent.workspaceId !== prior.workspaceId ||
        agent.machineId !== prior.machineId || agent.agentKind !== prior.agentKind ||
        agent.target?.binding !== prior.target?.binding || agent.refusal || !agent.capabilities.speak || agent.freshness !== "live") return stop("reply");
    seat.agent = agent;
    // A turn that ends while away is never eligible on return.
    if (seat.paused && (agent.pendingPrompt || agent.attention !== "working")) return stop("reply");
    if (agent.pendingPrompt || !["working", "idle", "done"].includes(agent.attention)) return interrupt();
    if (sample) return;
    if (standing) {
      // Don't consume the baseline or play anything until the host confirms
      // delivery. A fast reply can finish while the receipt is still in flight.
      const last = standing.lastCheck;
      if (last && !seat.spoken && agent.attention === "working") return interrupt();
      if (last && !seat.spoken && standing.base &&
          (prior.attention === "working" || last.attention !== agent.attention || last.finish?.id !== agent.finish?.id ||
           last.changedAt !== agent.changedAt || last.previewRevision !== agent.previewRevision)) {
        standing.lastCheck = agent;
        void complete(standing.base, start(), standing.startedAt);
      }
    } else if (prior.attention !== "working" && agent.attention === "working") {
      // An early snapshot can identify a stale tail, but the agent often
      // changes during that read. Never wait for it to start completion.
      workingSince = performance.now();
      const signal = start();
      void read(agent, signal).then(result => { if (!signal.aborted) checkpoint = result; });
    } else if (prior.attention === "working" && agent.attention !== "working" && active) {
      void complete(checkpoint, start(), workingSince);
    }
  }
  function listen(request: Request, agent?: AgentRecord, grant?: string) {
    if (!supported()) return;
    if (request.type === "speech.preview") {
      stop("preview");
      if (!seat?.paused) interrupt();
      const current = sample = new AbortController();
      return void play(request, "Here is how I sound.", AbortSignal.any([owner, current.signal]))
        .finally(() => { if (sample === current) sample = undefined; });
    }
    if (agent?.key !== request.agent_key || !grant || grant !== request.input_id || !agent.previewStamp || agent.refusal || agent.freshness !== "live" ||
        !agent.agentKind || !agent.capabilities.speak) return;
    if (seat?.paused) {
      sync(agent, grant); // Recheck the original seat, grant and occupant.
      if (seat?.paused) {
        seat.request = request;
        seat.paused = false;
        return;
      }
    }
    stop("reply");
    seat = { request, agent };
  }
  // Read the baseline before the submit so a fast reply can't become it.
  async function talk(request: Extract<Request, { type: "speech.listen" }>, agent: AgentRecord, text: string, deadline: AbortSignal) {
    if (!supported()) return;
    stop("reply");
    const standing: NonNullable<NonNullable<typeof seat>["standing"]> = { prompt: normalizedPrompt(text), startedAt: 0 };
    const armed = seat = { request, agent, standing };
    const signal = AbortSignal.any([start(), deadline]);
    const base = await read(agent, signal, true);
    if (seat !== armed) return;
    if (!base || signal.aborted) return stop("reply");
    standing.base = base;
    return (submitted?: { agent: AgentRecord; startedAt: number }) => {
      if (seat !== armed) return false;
      if (!submitted || deadline.aborted) {
        stop("reply");
        return false;
      }
      standing.lastCheck = submitted.agent;
      standing.startedAt = submitted.startedAt;
      sync();
      return seat === armed;
    };
  }
  return { stop, interrupt, input, listen, sync, talk, unavailable };
}
