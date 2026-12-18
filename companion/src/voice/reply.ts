import { setTimeout as delay } from "node:timers/promises";
import type { ConversationResponse, ConversationTurn } from "@ovis/protocol/conversation";
import { SPEECH_MAX_CHARS, type SpeechVoice } from "@ovis/protocol/speech";
import type { SessionHandle } from "@ovis/sdk/sessions";
import type { OvisTransport } from "@ovis/sdk/transport";
import type { AgentRecord } from "../model";
import type { Send } from "../ipc/server";

const voices: Record<AgentRecord["species"], SpeechVoice> = {
  sheep: "alba", bot: "george", crab: "anna", penguin: "cosette", arch: "jane", herald: "charles",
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

async function speak(host: OvisTransport, signal: AbortSignal, voice: SpeechVoice, text: string, id: number, binary: (p: Buffer) => void) {
  const response = await host.fetch("/api/speech", { method: "POST", signal,
    headers: { "content-type": "application/json" }, body: JSON.stringify({ text, voice }) });
  if (!response.ok || !response.body) throw Error();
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
}

function textOf(turn?: ConversationTurn) {
  return turn?.parts.flatMap(p => p.kind === "text" && !p.failed && p.phase !== "commentary" ? [p.text] : []).join("\n").trim() ?? "";
}

// The detached watch may replay a preview of the previous turn on subscribe.
// Snapshot previews belong to one exact file revision (Ovis ReplyPreview).
function follow(session: SessionHandle, agent: AgentRecord, signal: AbortSignal, scope: AbortController) {
  let text = "", finished = false, working = agent.attention === "working";
  let revision: { history_id: string; transcript_bytes: number; expires: number } | undefined;
  async function watch() {
    for await (const event of session.events({ role: "observe", signal })) {
      if (event.kind === "snapshot") {
        const pane = event.pane;
        if (pane?.terminal_id !== agent.terminalId || pane.parent_pane_id) return scope.abort();
        working = pane.agent_status === "working";
      }
      if (event.kind === "missed") return scope.abort();
      if (event.kind !== "frame") continue;
      const f = event.frame;
      if (f.type === "pane-exited") return scope.abort();
      if (f.type === "pane-status") working = f.agent_status === "working";
      if (f.type !== "conversation-delta" || !agent.capabilities.reply_stream || f.kind === "thinking") continue;
      const snapshot = f.claude_preview ?? f.codex_preview;
      if ((f.reset && !f.final) || f.resync) { text = ""; revision = undefined; }
      if (snapshot) revision = { ...snapshot, expires: performance.now() + 3000 };
      text = snapshot?.text ?? text + (f.delta ?? "");
      finished = !!f.final;
    }
  }
  void watch().catch(() => {}).finally(() => { text = ""; finished = false; });
  return (page: ConversationResponse, answer?: ConversationTurn) => {
    const last = answer?.parts.at(-1);
    if (answer?.role === "assistant" && last?.kind === "text" && !last.failed && last.phase !== "commentary" && !working) {
      return { text: textOf(answer), flush: true, final: true };
    }
    if (revision && (revision.history_id !== page.history_id || revision.transcript_bytes !== page.transcript_bytes ||
        revision.expires <= performance.now())) text = "";
    return { text: text.trimStart(), flush: finished, final: false };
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

// Take the baseline before submit, but start no speech until the targeted
// receipt. A watch is pane-scoped, not proof that a turn belongs to World.
export async function prepareReply(session: SessionHandle, host: OvisTransport, agent: AgentRecord,
  msg: { text: string; confirm_id: string }, owner: AbortSignal, send: Send, binary: (p: Buffer) => void) {
  const { reply_stream, reply_final } = agent.capabilities;
  if (agent.helper || agent.parentKey) return async () => {};
  const base = (reply_stream || reply_final) && await session.read({ prompts: 2,
    signal: AbortSignal.any([owner, AbortSignal.timeout(1800)]) }).catch(() => null);
  const identity = { type: "voice.reply.text", agent_key: agent.key, confirm_id: msg.confirm_id };
  const fallback = () => send({ ...identity, sentence_id: ++nextId, text: "Read the reply on the terminal", final: true });
  return async () => {
    if (owner.aborted) return;
    if (!base || base.source === "scrollback") return fallback();
    const scope = new AbortController();
    const signal = AbortSignal.any([scope.signal, owner, AbortSignal.timeout(300000)]);
    const preview = follow(session, agent, signal, scope);
    const old = base.turns.findLast(t => t.role === "user");
    let spoken = "";
    try {
      while (!signal.aborted) {
        const page = await session.read({ prompts: 2, signal });
        if (page.history_id !== base.history_id || page.source !== base.source) return;
        const index = page.turns.findLastIndex(t => t.role === "user");
        const question = page.turns[index];
        if (question && (!old || question.ts !== old.ts || textOf(question) !== textOf(old))) {
          if (textOf(question) !== msg.text.trim() || question.parts.some(p => p.kind !== "text")) return;
          const { text, flush, final } = preview(page, page.turns[index + 1]);
          if (text.startsWith(spoken)) {
            while (!signal.aborted) {
              const part = nextSentence(text.slice(spoken.length), flush);
              if (!part) break;
              spoken += part;
              const sentence = part.trim();
              if (!sentence) continue;
              const caption = { ...identity, sentence_id: ++nextId, text: sentence };
              send({ ...caption, final: false });
              let error = "";
              try { await speak(host, signal, voices[agent.species], sentence, caption.sentence_id, binary); }
              catch { error = "Voice unavailable"; }
              if (!signal.aborted) send({ ...caption, final: true, error });
            }
          }
          if (final) return;
        }
        await delay(reply_stream ? 100 : 250, undefined, { signal });
      }
    } catch { /* Lost interest or transcript: never retry the submit. */ }
    finally { scope.abort(); }
  };
}
