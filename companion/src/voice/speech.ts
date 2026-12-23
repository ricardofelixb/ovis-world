// Pocket TTS's built-in English voices.
export const SPEECH_VOICES = [
  "alba", "anna", "azelma", "bill_boerst", "caro_davy", "charles", "cosette", "eponine", "eve", "fantine", "george",
  "jane", "jean", "javert", "marius", "mary", "michael", "paul", "peter_yearsley", "stuart_bell", "vera",
] as const;
export type SpeechVoice = (typeof SPEECH_VOICES)[number];
export const SPEECH_DEFAULT_VOICE: SpeechVoice = "alba";

// The longest text one engine request may carry.
export const SPEECH_MAX_CHARS = 1000;
// The shortest chunk after the first, so a reply opening with "Sure." doesn't crawl along in tiny requests.
const MIN_CHARS = 60;

// The words a listener should hear: code blocks, tables, images and addresses go, link text and prose stay.
export function speechText(markdown: string): string {
  return markdown
    .replace(/```[\s\S]*?(?:```|$)/g, "\n")
    .replace(/^[ \t]*\|.*\|[ \t]*$/gm, "")
    .replace(/!\[[^\]]*\]\([^)]*\)/g, "")
    .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
    .replace(/https?:\/\/\S+/g, "")
    .replace(/(\*\*|__|~~|\*|_)(\S(?:.*?\S)?)\1/g, "$2")
    .replace(/`([^`]*)`/g, "$1")
    .replace(/^[ \t]{0,3}(?:#{1,6}\s+|>\s?|[-*+]\s+|\d+[.)]\s+)/gm, "")
    .replace(/^[ \t]*[-*_]{3,}[ \t]*$/gm, "")
    .split(/\n{2,}/)
    .map(block => block.replace(/\s+/g, " ").trim())
    .filter(block => /[\p{L}\p{N}]/u.test(block))
    .join("\n\n");
}

// Chunks of whole sentences. The first is one sentence, so speech starts soon. Each later one is at most twice as
// long as the one before, up to `size`: the engine speaks faster than it plays, so the next is ready in time.
export function speechChunks(text: string, size = 300): string[] {
  const sentences = text.split(/\n{2,}/).flatMap(block => block.match(/.+?(?:[.!?]+["')\]]*(?=\s|$)|$)\s*/g) ?? [])
    .map(sentence => sentence.trim()).filter(Boolean)
    .flatMap(sentence => {
      const parts: string[] = [];
      let rest = sentence;
      while (rest.length > SPEECH_MAX_CHARS) {
        const cut = rest.lastIndexOf(" ", SPEECH_MAX_CHARS);
        const at = cut > 0 ? cut : SPEECH_MAX_CHARS;
        parts.push(rest.slice(0, at));
        rest = rest.slice(at).trim();
      }
      return [...parts, rest];
    });
  const chunks: string[] = [];
  let limit = 0;
  for (const sentence of sentences) {
    const last = chunks.length > 1 ? chunks[chunks.length - 1]! : null;
    if (last !== null && last.length + sentence.length + 1 <= limit) {
      chunks[chunks.length - 1] = `${last} ${sentence}`;
      continue;
    }
    if (chunks.length > 0) limit = Math.min(size, Math.max(MIN_CHARS, 2 * chunks[chunks.length - 1]!.length));
    chunks.push(sentence);
  }
  return chunks;
}

// A WAV's sample format and where its samples start, or null until its whole header has come.
export function wavFormat(bytes: Uint8Array): { rate: number; channels: number; start: number } | null {
  if (bytes.length < 12) return null;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const tag = (at: number) => String.fromCharCode(...bytes.subarray(at, at + 4));
  if (tag(0) !== "RIFF" || tag(8) !== "WAVE") throw new Error("speech is not WAV");
  let format: { rate: number; channels: number } | null = null;
  for (let at = 12; at + 8 <= bytes.length;) {
    const id = tag(at), size = view.getUint32(at + 4, true);
    // A streamed WAV's data size is a placeholder. Its samples run to the end of the stream.
    if (id === "data") {
      if (format === null) throw new Error("speech WAV has no format before its samples");
      return { ...format, start: at + 8 };
    }
    if (at + 8 + size > bytes.length) return null;
    if (id === "fmt ") {
      if (view.getUint16(at + 8, true) !== 1 || view.getUint16(at + 22, true) !== 16) throw new Error("speech is not 16-bit PCM");
      format = { channels: view.getUint16(at + 10, true), rate: view.getUint32(at + 12, true) };
    }
    at += 8 + size + (size % 2);
  }
  return null;
}
