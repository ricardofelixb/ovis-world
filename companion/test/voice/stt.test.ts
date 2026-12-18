import { expect, test } from "bun:test";
import { dictation } from "../../src/voice/dictation";
import { startFakeOvis } from "../fake-ovis";

const wav = await Bun.file(import.meta.dir + "/ready.wav").bytes();
const availableLocal = () => true;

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
  const pending = voice.take(1, wav);
  voice.cancel();
  await pending;
  expect(aborted).toBeTrue();
  expect(frames).toBeEmpty();
});

test("auto checks configuration without uploading, then falls back locally", async () => {
  for (const status of [200, 403, 409]) {
    const paths: string[] = [], frames: unknown[] = [];
    const voice = await dictation({ via: "auto", host: async path => {
      paths.push(path);
      return Response.json({ configured: false, error: { message: "Owner only" } }, { status });
    } }, f => frames.push(f), { availableLocal, transcribeLocal: async () => "exact " });
    await voice.take(2, wav);
    expect(paths).toEqual(["/api/voice"]);
    expect(frames).toContainEqual({ type: "voice.transcript", clip_id: 2, final: "exact " });
  }
});

test("remote owner streams deltas and final before optional polish", async () => {
  const fake = await startFakeOvis("prompt-card");
  try {
    const frames: unknown[] = [];
    const voice = await dictation({ via: "vps", host: (path, init) => fetch(fake.url + path, init) }, f => frames.push(f));
    await voice.take(3, wav);
    expect(frames.slice(0, 2)).toEqual(["delta", "final"].map(field => ({ type: "voice.transcript", clip_id: 3, [field]: "Chart the southern sky" })));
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
      expect(form.get("polish")).toBe("1");
      if (status !== 200) return Response.json({ error: { message } }, { status });
      const data = new TextEncoder().encode('{"type":"done","text":"é"}\n{"type":"polished","text":"É."}');
      return new Response(new ReadableStream({ start(c) { for (const byte of data) c.enqueue(Uint8Array.of(byte)); c.close(); } }));
    } }, f => frames.push(f));
    await voice.take(4, wav);
    if (status === 200) expect(frames[1]).toMatchObject({ polished: "É." });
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
      await voice.take(1, wav);
      await voice.take(2, wav);
      expect(uploads).toBe(2);
      expect(voice.reason).toBe("");
      expect(frames).toEqual([
        ...(fallback ? [{ type: "voice.transcript", clip_id: 1, final: "local" }] : []),
        { type: "voice.end", clip_id: 1, error: fallback ? "" : "Couldn't transcribe that" },
        { type: "voice.transcript", clip_id: 2, final: "second take" },
        { type: "voice.end", clip_id: 2, error: "" },
      ]);
    }
  }
});

test("local errors drop the take without exposing engine detail", async () => {
  const frames: unknown[] = [];
  const voice = await dictation({ via: "offline" }, f => frames.push(f), {
    availableLocal, transcribeLocal: async () => { throw Error("private"); },
  });
  await voice.take(5, wav);
  expect(frames).toEqual([{ type: "voice.end", clip_id: 5, error: "Couldn't transcribe that" }]);
});
