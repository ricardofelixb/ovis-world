import { setTimeout as delay } from "node:timers/promises";
import { awaitingCodexReply, awaitingClaudeReply, type ConversationTurn } from "@ovis/protocol/conversation";
import { isDeepStrictEqual } from "node:util";
import type { NativeEnter } from "../terminal/input";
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

// The transport reports accepted bytes, not a conversation receipt. Keep the
// previous user turn in view: a matching *last* question alone isn't evidence.
export async function followReply(session: SessionHandle, host: OvisTransport,
  { agent, evidence, input_id, signal: owner, speak: requested }: NativeEnter, send: Send, binary: (p: Buffer) => void) {
    const { reply_stream, reply_final } = agent.capabilities;
    if (!requested || !evidence || owner.aborted || agent.helper || agent.parentKey || !(reply_stream || reply_final)) return;
    const base = evidence.before;
    const old = base.turns.findLast(t => t.role === "user");
    if (!base.history_id || base.source === "scrollback" || (old ? !old.ts : base.turns.length || base.cursor)) return;
    const identity = { type: "voice.reply.text", agent_key: agent.key, confirm_id: input_id };
    let confirmed: ConversationTurn | undefined;
    const scope = new AbortController();
    const signal = AbortSignal.any([scope.signal, owner, AbortSignal.timeout(300000)]);
    let preview: { source: string; bytes: number; text: string } | undefined;
    let spoken = "", working = agent.attention === "working";
    async function watch() {
      for await (const event of session.events({ role: "observe", signal })) {
        if (event.kind === "snapshot") {
          if (event.pane?.terminal_id !== agent.terminalId || event.pane.parent_pane_id) return scope.abort();
          working = event.pane.agent_status === "working";
        }
        if (event.kind === "missed") return scope.abort();
        if (event.kind !== "frame") continue;
        const f = event.frame;
        if (f.type === "pane-exited") return scope.abort();
        if (f.type === "pane-status") working = f.agent_status === "working";
        if (f.type !== "conversation-delta" || !reply_stream || f.kind === "thinking") continue;
        // Plain pane deltas may belong to another user. Like Ovis Web,
        // require a provider snapshot bound to this exact transcript offset.
        if (f.reset || f.resync) preview = undefined;
        const snapshot = f.claude_preview ?? f.codex_preview;
        if (snapshot?.history_id === base.history_id && snapshot) preview = {
          source: f.claude_preview ? "claude-transcript" : "codex-transcript",
          bytes: snapshot.transcript_bytes, text: snapshot.text,
        };
      }
    }
    void watch().catch(() => scope.abort());
    try {
      while (!signal.aborted) {
        const page = await session.read({ prompts: 2, signal });
        if (signal.aborted || page.history_id !== base.history_id || page.source !== base.source) return;
        const anchor = old ? page.turns.findLastIndex(t => isDeepStrictEqual(t, old)) : -1;
        if (old ? anchor < 0 || page.turns.some((t, i) => i !== anchor && t.role === "user" && t.ts === old.ts) : page.cursor) return;
        const tail = page.turns.slice(anchor + 1);
        const index = tail.findIndex(t => t.role === "user");
        const question = tail[index];
        if (!question && confirmed) return;
        if (question) {
          if (!question.ts || tail.length > index + 2 || tail[index + 1]?.role === "user" ||
            question.parts.some(p => p.kind !== "text" || p.failed) || !evidence.matches(textOf(question)) ||
            (confirmed && !isDeepStrictEqual(confirmed, question))) return;
          confirmed = question;
          const answer = tail[index + 1];
          const last = answer?.parts.at(-1);
          const final = answer?.role === "assistant" && last?.kind === "text" && !last.failed && last.phase !== "commentary" && !working;
          const bound = preview && preview.source === page.source && page.transcript_bytes !== undefined &&
            page.transcript_bytes === preview.bytes && (page.source === "claude-transcript" ? awaitingClaudeReply : awaitingCodexReply)(page.turns.at(-1));
          const text = final ? textOf(answer) : bound ? preview.text.trimStart() : "";
          if (text.startsWith(spoken)) {
            while (!signal.aborted) {
              const rest = text.slice(spoken.length);
              const boundary = /[.!?。！？]+[”'"’]*(?=\s|$)|\n/u.exec(rest);
              let end = boundary ? boundary.index + boundary[0].length : final ? rest.length : 0;
              if (end > SPEECH_MAX_CHARS || (!end && rest.length > SPEECH_MAX_CHARS)) {
                end = SPEECH_MAX_CHARS;
                if (/[\uD800-\uDBFF]/.test(rest[end - 1]!)) end--;
              }
              if (!end) break;
              spoken += rest.slice(0, end);
              const sentence = rest.slice(0, end).trim();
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
    } catch { /* Lost interest or transcript: no replay. */ }
    finally { scope.abort(); }
}
