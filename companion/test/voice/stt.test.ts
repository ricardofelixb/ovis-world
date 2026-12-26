import { expect, test } from "bun:test";
import { dictation } from "../../src/voice/dictation";
import { startFakeOvis } from "../fake-ovis";

const wav = await Bun.file(import.meta.dir + "/ready.wav").bytes();
const availableLocal = () => true;
const capture = (values: string[]) => async (text: string) => { values.push(text); return true; };

test("offline never probes Ovis and cancel aborts an in-flight take", async () => {
  const frames: unknown[] = [];
  let aborted = false;
  const voice = await dictation({ via: "offline", host: async () => { throw Error("network"); } }, f => frames.push(f), {
    availableLocal, transcribeLocal: async (audio, signal) => {
      expect(audio).toEqual(wav);
      await new Promise<void>(resolve => signal!.addEventListener("abort", () => { aborted = true; resolve(); }));
      return "late";
    },
  });
  const inserted: string[] = [];
  const pending = voice.take(1, wav, capture(inserted));
  voice.cancel();
  await pending;
  expect(aborted).toBeTrue();
  expect(inserted).toBeEmpty();
  expect(frames).toBeEmpty();
});

test("auto checks configuration without uploading, then falls back locally", async () => {
  for (const status of [200, 403, 409]) {
    const paths: string[] = [], frames: unknown[] = [];
    const voice = await dictation({ via: "auto", host: async path => {
      paths.push(path);
      return Response.json({ configured: false, error: { message: "Owner only" } }, { status });
    } }, f => frames.push(f), { availableLocal, transcribeLocal: async () => "exact " });
    const inserted: string[] = [];
    await voice.take(2, wav, capture(inserted));
    expect(paths).toEqual(["/api/voice"]);
    expect(inserted).toEqual(["exact "]);
    expect(frames).toEqual([{ type: "voice.end", clip_id: 2, error: "" }]);
  }
});

test("remote owner inserts only the completed transcript; wait for the terminal receipt", async () => {
  const fake = await startFakeOvis("prompt-card");
  try {
    const frames: unknown[] = [];
    const voice = await dictation({ via: "vps", host: (path, init) => fetch(fake.url + path, init) }, f => frames.push(f));
    const receipt = Promise.withResolvers<boolean>();
    const inserted: string[] = [];
    const take = voice.take(3, wav, async text => { inserted.push(text); return receipt.promise; });
    for (let i = 0; i < 100 && !inserted.length; i++) await Bun.sleep(5);
    expect(inserted).toEqual(["Chart the southern sky"]);
    expect(frames).toBeEmpty();
    receipt.resolve(false);
    await take;
    expect(frames).toEqual([{ type: "voice.end", clip_id: 3, error: expect.stringContaining("terminal") }]);
  } finally { await fake.close(); }
});

test("multipart, split UTF-8 events and hosted refusal messages", async () => {
  for (const status of [200, 409, 403]) {
    const message = status === 409 ? "Set an OpenAI API key for voice input" : "Owner only";
    const frames: unknown[] = [];
    const voice = await dictation({ via: "local-owner", host: async (path, init) => {
      if (path === "/api/voice") return Response.json({ configured: true });
      const form = init?.body as FormData;
      expect((form.get("audio") as Blob).size).toBe(wav.length);
      expect(form.get("mode")).toBe("terminal");
      expect(form.get("polish")).toBe("0");
      if (status !== 200) return Response.json({ error: { message } }, { status });
      const data = new TextEncoder().encode('{"type":"done","text":"é"}\n{"type":"polished","text":"É."}');
      return new Response(new ReadableStream({ start(c) { for (const byte of data) c.enqueue(Uint8Array.of(byte)); c.close(); } }));
    } }, f => frames.push(f));
    const inserted: string[] = [];
    await voice.take(4, wav, capture(inserted));
    expect(inserted).toEqual(status === 200 ? ["é"] : []);
    if (status === 200) expect(frames).toEqual([{ type: "voice.end", clip_id: 4, error: "" }]);
    else expect(frames).toEqual([{ type: "voice.end", clip_id: 4, error: `Voice input isn't set up: ${message}` }]);
    expect(voice.reason).toBe("");
  }
});

test("a failed hosted take does not disable the next take or permanently switch auto to offline", async () => {
  for (const via of ["vps", "local-owner", "auto"] as const) {
    for (const fallback of via === "auto" ? [false, true] : [false]) {
      const frames: unknown[] = [];
      let uploads = 0;
      const voice = await dictation({ via, host: async path => {
        if (path === "/api/voice") return Response.json({ configured: true });
        if (++uploads === 1) return via === "local-owner" ? new Response("{") : Response.json({ type: "error", text: "no speech" });
        return Response.json({ type: "done", text: "second take" });
      } }, f => frames.push(f), { availableLocal: () => fallback, transcribeLocal: async () => "local" });
      const inserted: string[] = [];
      await voice.take(1, wav, capture(inserted));
      await voice.take(2, wav, capture(inserted));
      expect(inserted).toEqual(fallback ? ["local", "second take"] : ["second take"]);
      expect(uploads).toBe(2);
      expect(voice.reason).toBe("");
      expect(frames).toEqual([
        { type: "voice.end", clip_id: 1, error: fallback ? "" : "Couldn't transcribe that" },
        { type: "voice.end", clip_id: 2, error: "" },
      ]);
    }
  }
});

test("partial, duplicate or failed finals never reach the terminal", async () => {
  for (const types of [["delta"], ["done", "done"], ["done", "error"]]) {
    const frames: unknown[] = [], inserted: string[] = [];
    const voice = await dictation({ via: "vps", host: async path => path === "/api/voice" ? Response.json({ configured: true })
      : new Response(types.map(type => JSON.stringify({ type, text: "private" })).join("\n")) }, f => frames.push(f));
    await voice.take(6, wav, capture(inserted));
    expect(inserted).toBeEmpty();
    expect(frames).toEqual([{ type: "voice.end", clip_id: 6, error: "Couldn't transcribe that" }]);
  }
});

test("local errors drop the take without exposing engine detail", async () => {
  const frames: unknown[] = [];
  const voice = await dictation({ via: "offline" }, f => frames.push(f), {
    availableLocal, transcribeLocal: async () => { throw Error("private"); },
  });
  await voice.take(5, wav, capture([]));
  expect(frames).toEqual([{ type: "voice.end", clip_id: 5, error: "Couldn't transcribe that" }]);
});

test("without speech to text it says where that is missing", async () => {
  const host = async () => Response.json({ configured: false });
  const missing = async (via: "auto" | "vps" | "local-owner" | "offline" | "off", local: boolean) =>
    (await dictation({ via, host }, () => {}, { availableLocal: () => local, transcribeLocal: async () => "" })).missing;
  expect(await missing("offline", false)).toBe("local");
  for (const via of ["vps", "local-owner", "auto"] as const) expect(await missing(via, false)).toBe("host");
  expect(await missing("off", true)).toBe("off");
  for (const via of ["offline", "auto"] as const) expect(await missing(via, true)).toBeUndefined();
});

test("wake warms local STT only when local dictation will be used", async () => {
  const checkWake = async (via: "auto" | "vps" | "local-owner" | "offline" | "off", configured: boolean, localAvailable: boolean) => {
    let wakes = 0;
    const voice = await dictation(
      { via, host: async () => Response.json({ configured }) },
      () => {},
      { availableLocal: () => localAvailable, transcribeLocal: async () => "", wakeLocal: () => { wakes++; } },
    );
    voice.wake();
    return wakes;
  };
  expect(await checkWake("offline", false, true)).toBe(1);
  expect(await checkWake("offline", false, false)).toBe(0);
  expect(await checkWake("auto", false, true)).toBe(1);
  expect(await checkWake("auto", true, true)).toBe(0);
  expect(await checkWake("vps", true, true)).toBe(0);
  expect(await checkWake("off", false, true)).toBe(0);
});
