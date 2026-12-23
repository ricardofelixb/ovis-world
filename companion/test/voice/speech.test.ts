import { expect, test } from "bun:test";
import schema from "../../../contracts/ipc/v1/message.schema.json";
import { SPEECH_DEFAULT_VOICE, SPEECH_MAX_CHARS, SPEECH_VOICES, speechChunks, speechText, wavFormat } from "../../src/voice/speech";

test("the voice list is the one the game can ask for", () => {
  expect([...SPEECH_VOICES] as string[]).toEqual(schema.definitions.speechVoice.enum);
  expect(SPEECH_DEFAULT_VOICE).toBe("alba");
});

test("a reply is read without its code, tables and addresses, the first stretch one sentence", () => {
  const text = speechText("## Done\n\nI fixed **the bug** in `auth.ts`. See [the PR](https://x.y/1).\n\n```ts\nconst a = 1;\n```\n\n| a | b |\n|---|---|\n\n- Tests pass. Ship it?");
  expect(text).toBe("Done\n\nI fixed the bug in auth.ts. See the PR.\n\nTests pass. Ship it?");
  expect(speechChunks(text)).toEqual(["Done", "I fixed the bug in auth.ts. See the PR. Tests pass. Ship it?"]);
});

test("no stretch is longer than one request", () => {
  const chunks = speechChunks(`${"word ".repeat(500)}${"x".repeat(2 * SPEECH_MAX_CHARS + 1)}`);
  expect(chunks.every(chunk => chunk.length > 0 && chunk.length <= SPEECH_MAX_CHARS)).toBeTrue();
  expect(chunks.join("").replaceAll(" ", "")).toBe("word".repeat(500) + "x".repeat(2 * SPEECH_MAX_CHARS + 1));
});

test("a WAV's format is known only once its header has come", () => {
  const wav = Buffer.from("524946460000000057415645666d7420100000000100010" + "0c05d000080bb00000200100064617461ffffffff", "hex");
  expect(wavFormat(wav.subarray(0, 40))).toBeNull();
  expect(wavFormat(wav)).toEqual({ rate: 24000, channels: 1, start: 44 });
  expect(() => wavFormat(Buffer.from("not a WAV file"))).toThrow();
});
