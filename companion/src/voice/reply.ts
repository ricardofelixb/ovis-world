import type { DeskAction, Send } from "../ipc/server";
import type { SpeechEngine } from "./engine";
import { speechChunks, wavFormat, type SpeechVoice } from "./speech";

type Preview = Extract<DeskAction, { type: "speech.preview" }>;
type Reply = { agent_key: string; confirm_id: string; voice: SpeechVoice };
let nextId = 0;

async function streamSpeech(engine: SpeechEngine, owner: AbortSignal, voice: SpeechVoice, text: string, preview: boolean,
  id: number, binary: (packet: Buffer) => void, onStart: () => void) {
  const signal = AbortSignal.any([owner, AbortSignal.timeout(preview ? 8000 : 30000)]);
  const maxBytes = 48000 * (preview ? 8 : 120);
  let held: Buffer = Buffer.alloc(0), started = false, total = 0, seq = 0;
  for await (const bytes of engine.speak(text, voice, signal)) {
    signal.throwIfAborted();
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
      onStart();
    }
    while (held.length >= 2) {
      signal.throwIfAborted();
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
  if (!total || held.length) throw Error();
}

export function endReply(send: Send, agent_key: string, confirm_id: string, error: string) {
  send({ type: "voice.reply.text", agent_key, confirm_id, sentence_id: ++nextId, text: "", final: true, more: false, error });
}

export function player(engine: SpeechEngine, send: Send, binary: (p: Buffer) => void) {
  return async function play(request: Preview | Reply, speech: string, signal: AbortSignal): Promise<boolean> {
    const preview = "type" in request;
    const chunks = preview ? [speech] : speechChunks(speech).map(chunk => chunk.toWellFormed());
    if (!chunks.length) return false;
    for (let i = 0; i < chunks.length && !signal.aborted; i++) {
      const text = chunks[i]!;
      const frame = { confirm_id: request.confirm_id, sentence_id: ++nextId,
        ...preview ? { type: "speech.preview.audio" } : {
          type: "voice.reply.text", agent_key: request.agent_key, text, more: i + 1 < chunks.length,
        } };
      let error = "";
      try {
        await streamSpeech(engine, signal, request.voice, text, preview, frame.sentence_id, binary,
          () => send({ ...frame, final: false }));
      } catch { error = "Voice unavailable"; }
      if (signal.aborted) break;
      send({ ...frame, final: true, error });
      if (error) break;
    }
    return true;
  };
}

// Keeps sample playback independent of the core connection.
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
