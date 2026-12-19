import type { VoiceEvent } from "../../src/ovis/protocol";

// Ovis voice transcription NDJSON stream
export function transcription(text = "Chart the southern sky") {
  const events: VoiceEvent[] = [{ type: "delta", text }, { type: "done", text }];
  return new Response(events.map(event => JSON.stringify(event) + "\n").join(""), {
    headers: { "content-type": "application/x-ndjson; charset=utf-8" },
  });
}

// Optional host speech synthesis WAV response: 10 ms mono PCM silence at 24 kHz.
export function speech(pcm: Buffer = Buffer.alloc(480)) {
  const wav = Buffer.alloc(44 + pcm.length);
  pcm.copy(wav, 44);
  wav.write("RIFF");
  wav.writeUInt32LE(wav.length - 8, 4);
  wav.write("WAVEfmt ", 8);
  wav.writeUInt32LE(16, 16);
  wav.writeUInt16LE(1, 20);
  wav.writeUInt16LE(1, 22);
  wav.writeUInt32LE(24000, 24);
  wav.writeUInt32LE(48000, 28);
  wav.writeUInt16LE(2, 32);
  wav.writeUInt16LE(16, 34);
  wav.write("data", 36);
  wav.writeUInt32LE(wav.length - 44, 40);
  return new Response(wav, { headers: { "content-type": "audio/wav" } });
}
