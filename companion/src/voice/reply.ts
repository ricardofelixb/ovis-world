import { setTimeout as delay } from "node:timers/promises";
import { isDeepStrictEqual } from "node:util";
import {
  awaitingCodexReply, awaitingClaudeReply, PREVIEW_REPLAY_MS,
  type ConversationResponse, type ConversationTurn,
} from "../ovis/protocol";
import { SPEECH_MAX_CHARS, type SpeechVoice } from "../ovis/extensions/speech";
import type { OvisTransport, SessionHandle } from "../ovis/sdk";
import type { NativeEnter } from "../terminal/input";
import type { AgentRecord } from "../model";
import type { Send } from "../ipc/server";

const voices: Record<AgentRecord["species"], SpeechVoice> = {
  sheep: "alba", bot: "george", pi: "eve", crab: "anna", penguin: "cosette", arch: "jane", herald: "charles",
};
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
  binary: (p: Buffer) => void, onStart: () => void): Promise<"ok" | "unsupported"> {
  const response = await host.fetch("/api/speech", { method: "POST", signal,
    headers: { "content-type": "application/json" }, body: JSON.stringify({ text, voice }) });
  if (response.status === 404 || response.status === 501) {
    void response.body?.cancel();
    return "unsupported";
  }
  if (!response.ok || !response.body) throw Error();
  onStart();
  let held = Buffer.alloc(0), start = 0, seq = 0;
  for await (const bytes of response.body) {
    signal.throwIfAborted();
    held = Buffer.concat([held, bytes]);
    if (!start) {
      start = dataOffset(held);
      if (!start) continue;
      held = held.subarray(start);
    }
    while (held.length >= 2) {
      const count = Math.min(16384, held.length & ~1);
      const packet = Buffer.alloc(16 + count);
      packet.writeUInt32LE(1); packet.writeUInt32LE(id, 4); packet.writeUInt32LE(seq++, 8); packet.writeUInt32LE(2, 12);
      held.copy(packet, 16, 0, count);
      binary(packet);
      held = held.subarray(count);
    }
  }
  if (!seq || held.length) throw Error();
  return "ok";
}

function textOf(turn?: ConversationTurn) {
  return turn?.parts.flatMap(p => p.kind === "text" && !p.failed && p.phase !== "commentary" ? [p.text] : []).join("\n").trim() ?? "";
}

// A watch can replay an old preview on subscribe. A bare pane delta has no
// transcript identity, even after receiving a valid snapshot.
function follow(session: SessionHandle, agent: AgentRecord, signal: AbortSignal, scope: AbortController) {
  let preview: { source: string; history_id: string; transcript_bytes: number; text: string; expires: number } | undefined;
  let working = agent.attention === "working";
  async function watch() {
    for await (const event of session.events({ role: "observe", signal })) {
      if (event.kind === "snapshot") {
        const pane = event.pane;
        if (pane?.terminal_id !== agent.terminalId || pane.parent_pane_id) return;
        working = pane.agent_status === "working";
      }
      if (event.kind === "missed") return;
      if (event.kind !== "frame") continue;
      const f = event.frame;
      if (f.type === "pane-exited") return;
      if (f.type === "pane-status") working = f.agent_status === "working";
      if (f.type !== "conversation-delta" || !agent.capabilities.reply_stream || f.kind === "thinking") continue;
      const snapshot = f.claude_preview ?? f.codex_preview;
      if (f.reset || f.resync) preview = undefined;
      if (snapshot) preview = { ...snapshot, source: f.claude_preview ? "claude-transcript" : "codex-transcript",
        expires: performance.now() + 3 * PREVIEW_REPLAY_MS };
    }
  }
  void watch().then(() => scope.abort(), () => scope.abort());
  return (page: ConversationResponse, answer?: ConversationTurn) => {
    const last = answer?.parts.at(-1);
    if (answer?.role === "assistant" && last?.kind === "text" && !last.failed && last.phase !== "commentary" && !working) {
      return { text: textOf(answer), final: true };
    }
    const awaiting = page.source === "claude-transcript" ? awaitingClaudeReply : awaitingCodexReply;
    const text = preview && preview.source === page.source && preview.history_id === page.history_id &&
      page.transcript_bytes !== undefined && page.transcript_bytes === preview.transcript_bytes &&
      performance.now() < preview.expires && awaiting(page.turns.at(-1)) ? preview.text.trimStart() : "";
    return { text, final: false };
  };
}

function nextSentence(rest: string, flush: boolean) {
  const boundary = /[.!?。！？]+[”'"’]*(?=\s|$)|\n/u.exec(rest);
  const end = boundary ? boundary.index + boundary[0].length : flush ? rest.length : 0;
  if (end > SPEECH_MAX_CHARS || (!end && rest.length > SPEECH_MAX_CHARS)) {
    const highSurrogate = /[\uD800-\uDBFF]/.test(rest[SPEECH_MAX_CHARS - 1]!);
    return rest.slice(0, SPEECH_MAX_CHARS - Number(highSurrogate));
  }
  return rest.slice(0, end);
}

// The transport reports accepted bytes, not a conversation receipt. Keep the
// previous user turn in view: a matching *last* question alone isn't evidence.
function attribution({ before, matches }: NonNullable<NativeEnter["evidence"]>) {
  if (!before.history_id || before.unavailable || before.source === "scrollback") return;
  const old = before.turns.findLast(t => t.role === "user");
  const anchors = (page: ConversationResponse) => page.turns.filter(t => t.role === "user" && t.ts === old?.ts);
  if (old ? !old.ts || anchors(before).length !== 1 : before.turns.length || before.cursor) return;
  let confirmed: ConversationTurn | undefined;
  return (page: ConversationResponse) => {
    if (page.unavailable || page.history_id !== before.history_id || page.source !== before.source) return;
    const anchor = old ? page.turns.findIndex(t => isDeepStrictEqual(t, old)) : -1;
    if (old ? anchor < 0 || anchors(page).length !== 1 : page.cursor) return;
    const tail = page.turns.slice(anchor + 1);
    const index = tail.findIndex(t => t.role === "user");
    const question = tail[index];
    if (!question) return confirmed ? undefined : { waiting: true } as const;
    const part = question.parts[0];
    if (!question.ts || (!old && index !== 0) || tail.length > index + 2 || tail[index + 1]?.role === "user" ||
      question.parts.length !== 1 || part?.kind !== "text" || part.failed || !matches(part.text) ||
      (confirmed && !isDeepStrictEqual(confirmed, question))) return;
    confirmed = question;
    return { waiting: false, answer: tail[index + 1] } as const;
  };
}

export async function followReply(session: SessionHandle, host: OvisTransport,
  { agent, evidence, input_id, signal: owner, speak: requested }: NativeEnter, send: Send, binary: (p: Buffer) => void) {
  const { reply_stream, reply_final, speak: canSpeak } = agent.capabilities;
  if (!requested || !canSpeak || !evidence || owner.aborted || agent.helper || agent.parentKey || !(reply_stream || reply_final)) return;
  const match = attribution(evidence);
  if (!match) return;
  const identity = { type: "voice.reply.text", agent_key: agent.key, confirm_id: input_id };
  const scope = new AbortController();
  const signal = AbortSignal.any([scope.signal, owner, AbortSignal.timeout(300000)]);
  const preview = follow(session, agent, signal, scope);
  let spoken = "";
  try {
    while (!signal.aborted) {
      const page = await session.read({ prompts: 2, signal });
      const turn = match(page);
      if (!turn || signal.aborted) return;
      const { text, final } = turn.waiting ? { text: "", final: false } : preview(page, turn.answer);
      if (text && !text.startsWith(spoken)) return;
      while (!signal.aborted) {
        const part = nextSentence(text.slice(spoken.length), final);
        if (!part) break;
        spoken += part;
        const sentence = part.trim();
        if (!sentence) continue;
        const caption = { ...identity, sentence_id: ++nextId, text: sentence };
        let started = false;
        const start = () => {
          if (started || signal.aborted) return;
          started = true;
          send({ ...caption, final: false });
        };
        let error = "";
        try {
          if (await speak(host, signal, voices[agent.species], sentence, caption.sentence_id, binary, start) === "unsupported") return;
        } catch {
          error = "Voice unavailable";
        }
        if (!signal.aborted) {
          start();
          send({ ...caption, final: true, error });
        }
      }
      if (final) return;
      await delay(reply_stream ? 100 : 250, undefined, { signal });
    }
  } catch { /* Lost interest or transcript: no replay. */ }
  finally { scope.abort(); }
}
