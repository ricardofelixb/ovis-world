import { expect, test } from "bun:test";
import { dictation } from "../../src/voice/dictation";

const wav = await Bun.file(import.meta.dir + "/ready.wav").bytes();
const availableLocal = () => true;

test("cancel aborts an in-flight local take without inserting or acknowledging it", async () => {
  const frames: unknown[] = [];
  let aborted = false;
  const voice = dictation("offline", f => frames.push(f), {
    availableLocal, transcribeLocal: async (audio, signal) => {
      expect(audio).toEqual(wav);
      await new Promise<void>(resolve => signal!.addEventListener("abort", () => { aborted = true; resolve(); }));
      return "late";
    },
  });
  const pending = voice.take(1, wav, async () => { throw Error("Unexpected insertion"); });
  voice.cancel();
  await pending;
  expect(aborted).toBeTrue();
  expect(frames).toBeEmpty();
});

test("the exact local transcript is inserted once, and the receipt waits for the terminal", async () => {
  for (const confirmed of [false, true]) {
    const frames: unknown[] = [];
    const voice = dictation("offline", f => frames.push(f), { availableLocal, transcribeLocal: async () => "é " });
    const started = Promise.withResolvers<string>();
    const receipt = Promise.withResolvers<boolean>();
    const pending = voice.take(2, wav, async text => { started.resolve(text); return receipt.promise; });
    expect(await started.promise).toBe("é ");
    expect(frames).toBeEmpty();
    receipt.resolve(confirmed);
    await pending;
    expect(frames).toEqual([{ type: "voice.end", clip_id: 2, error: confirmed ? "" : expect.stringContaining("terminal") }]);
  }
});

test("local failures hide engine details and do not disable future takes", async () => {
  const frames: unknown[] = [];
  let tries = 0;
  const voice = dictation("offline", f => frames.push(f), {
    availableLocal, transcribeLocal: async () => { if (++tries === 1) throw Error("private"); return "next"; },
  });
  const sent: string[] = [];
  const deliver = async (text: string) => { sent.push(text); return true; };
  await voice.take(3, wav, deliver);
  await voice.take(4, wav, deliver);
  expect(sent).toEqual(["next"]);
  expect(frames).toEqual([{ type: "voice.end", clip_id: 3, error: "Couldn't transcribe that" },
    { type: "voice.end", clip_id: 4, error: "" }]);
});

test("missing or disabled STT does not warm the engine", () => {
  for (const [via, available, missing] of [["off", true, "off"], ["offline", false, "local"], ["offline", true, undefined]] as const) {
    let wakes = 0;
    const voice = dictation(via, () => {}, {
      availableLocal: () => available, transcribeLocal: async () => "", wakeLocal: () => { wakes++; },
    });
    voice.wake();
    expect(voice.missing).toBe(missing);
    expect(wakes).toBe(missing ? 0 : 1);
  }
});
