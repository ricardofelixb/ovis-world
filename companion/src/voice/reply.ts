import { setTimeout as delay } from "node:timers/promises";
import { createOvisClient } from "@ovis/sdk/index";
import { SPEECH_MAX_CHARS, type SpeechVoice } from "../ovis/extensions/speech";
import { verifiedPreview } from "../ovis/preview";
import type { HttpTransportOptions, OvisTransport } from "../ovis/sdk";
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

function nextSentence(rest: string) {
  const boundary = /[.!?。！？]+[”'"’]*(?=\s|$)|\n/u.exec(rest);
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
  let seat: { request: Extract<Request, { type: "speech.listen" }>; agent: AgentRecord } | undefined;
  let checkpoint: ReturnType<typeof verifiedPreview> | undefined;
  function interrupt() {
    active?.abort();
    active = undefined;
    checkpoint = undefined;
  }
  function stop(channel: "reply" | "preview" | "all" = "all") {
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
      const part = nextSentence(rest);
      rest = rest.slice(part.length).trimStart();
      const text = part.trim();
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
  const read = (agent: AgentRecord, signal: AbortSignal) => verifiedPreview(client, world, agent,
    AbortSignal.any([signal, AbortSignal.timeout(1800)]));
  async function complete(request: Request, before: ReturnType<typeof read>, signal: AbortSignal) {
    const base = await before;
    if (!base || signal.aborted || (!base.preview && (base.visible || !base.empty))) return;
    // Done can arrive well before Codex replaces a commentary line. Let the
    // viewport settle through the completion window, then allow two rechecks
    // so a late repaint can still be confirmed rather than guessed at.
    const waits = base.visible ? [2000, 250, 250] : [0, 100, 250, 500, 1000];
    let visibleCandidate: string | undefined;
    for (const wait of waits) {
      const previousCandidate = visibleCandidate;
      visibleCandidate = undefined;
      if (wait) await delay(wait, undefined, { signal }).catch(() => {});
      if (signal.aborted || !seat) return;
      const result = await read(seat.agent, signal);
      if (!result || signal.aborted) continue;
      if (base.visible !== result.visible || base.conversation !== result.conversation) return;
      const answer = result.preview;
      if (!answer?.speech) continue;
      // The working snapshot either names the pending question, or still
      // shows the previous exchange. Never read that earlier answer aloud.
      if (base.visible && (result.revision <= base.revision || answer.candidate === base.preview?.candidate)) continue;
      const prior = base.preview;
      if (prior?.answered) {
        if (answer.previous !== prior.prompt || answer.prompt === prior.prompt) continue;
      } else if (prior ? answer.prompt !== prior.prompt : answer.previous) continue;
      if (base.visible) {
        visibleCandidate = answer.candidate;
        if (visibleCandidate !== previousCandidate) continue;
      }
      return play(request, answer.speech, signal);
    }
  }
  function sync(agent?: AgentRecord, grant?: string) {
    if (!supported()) return stop();
    if (!seat) return;
    const { agent: prior, request } = seat;
    if (!agent || grant !== request.input_id || agent.key !== request.agent_key || agent.previewStamp !== prior.previewStamp ||
        agent.terminalId !== prior.terminalId || agent.paneId !== prior.paneId || agent.workspaceId !== prior.workspaceId ||
        agent.target?.binding !== prior.target?.binding || agent.refusal || !agent.capabilities.speak || agent.freshness !== "live") return stop("reply");
    seat.agent = agent;
    if (agent.pendingPrompt || !["working", "idle", "done"].includes(agent.attention)) return interrupt();
    if (sample) return;
    if (prior.attention !== "working" && agent.attention === "working") {
      checkpoint = read(agent, start());
    } else if (prior.attention === "working" && agent.attention !== "working" && checkpoint && active) {
      const before = checkpoint;
      checkpoint = undefined;
      void complete(request, before, AbortSignal.any([owner, active.signal]));
    }
  }
  function listen(request: Request, agent?: AgentRecord, grant?: string) {
    if (!supported()) return;
    if (request.type === "speech.preview") {
      stop("preview");
      interrupt();
      const current = sample = new AbortController();
      return void play(request, "Here is how I sound.", AbortSignal.any([owner, current.signal]))
        .finally(() => { if (sample === current) sample = undefined; });
    }
    if (agent?.key !== request.agent_key || !grant || grant !== request.input_id || !agent.previewStamp || agent.refusal || agent.freshness !== "live" ||
        !agent.capabilities.reply_final || !agent.capabilities.speak || (!agent.target && agent.agentKind !== "codex")) return;
    stop("reply");
    seat = { request, agent };
  }
  return { stop, interrupt, listen, sync };
}
