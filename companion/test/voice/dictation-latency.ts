import assert from "node:assert/strict";
import { availableLocal, localBackend, stopLocal, transcribeLocal, wakeLocal } from "../../local-stt";
import { deskCard } from "../../src/ipc/card";
import { emptyWorld, reduce } from "../../src/model";
import { discover } from "../../src/ovis/discovery";
import { focusedOvisTerminal as focusedTerminal } from "../fake-ovis/focused-terminal";
import { startFakeOvis } from "../fake-ovis";
import { transcription } from "../fake-ovis/voice";
import { stubEngine, withSpeech } from "./fake-engine";

// End-to-end latency from second V press (voice.clip) to agent submit arrival and voice.end receipt.
// Simulates network RTT (HTTP + WS connect/attach/submit) and optionally runs real local STT.

function delay(ms: number, signal?: AbortSignal | null) {
  if (ms <= 0) return Promise.resolve();
  return new Promise<void>((resolve, reject) => {
    if (signal?.aborted) return reject(signal.reason);
    const timer = setTimeout(() => { signal?.removeEventListener("abort", onAbort); resolve(); }, ms);
    const onAbort = () => { clearTimeout(timer); reject(signal?.reason); };
    signal?.addEventListener("abort", onAbort, { once: true });
  });
}

function delayedWebSocket(rttMs: number) {
  const half = Math.round(rttMs / 2);
  const handshakeMs = Math.round(rttMs * 2.5);
  return class DelayedWebSocket {
    readonly CONNECTING = 0;
    readonly OPEN = 1;
    readonly CLOSING = 2;
    readonly CLOSED = 3;
    readyState = 0;
    onopen: ((event: unknown) => void) | null = null;
    onmessage: ((event: { data: unknown }) => void) | null = null;
    onclose: ((event: { code?: number; reason?: string }) => void) | null = null;
    onerror: ((event: unknown) => void) | null = null;
    private inner: WebSocket | undefined;
    private closed = false;

    constructor(url: string) {
      setTimeout(() => {
        if (this.closed) return;
        const inner = this.inner = new WebSocket(url);
        inner.onopen = event => {
          if (this.closed) return inner.close();
          this.readyState = 1;
          this.onopen?.(event);
        };
        inner.onmessage = event => {
          setTimeout(() => { if (!this.closed) this.onmessage?.({ data: event.data }); }, half);
        };
        inner.onerror = event => { if (!this.closed) this.onerror?.(event); };
        inner.onclose = event => {
          if (this.closed) return;
          this.closed = true;
          this.readyState = 3;
          this.onclose?.({ code: event.code, reason: event.reason });
        };
      }, handshakeMs);
    }

    send(data: string | ArrayBufferLike | ArrayBufferView) {
      setTimeout(() => {
        if (!this.closed && this.inner?.readyState === WebSocket.OPEN) {
          this.inner.send(typeof data === "string" ? data : new Uint8Array(ArrayBuffer.isView(data) ? data.buffer : data));
        }
      }, half);
    }

    close(code?: number, reason?: string) {
      if (this.closed) return;
      this.closed = true;
      this.readyState = 3;
      this.inner?.close(code, reason);
    }
  };
}

async function measureScenario(label: string, rttMs: number, sttMs: number, mode: "voiced" | "unvoiced" | "broadcast", runs = 5) {
  const owner = new AbortController();
  const initial = new AbortController();
  let submitAt = 0;
  const roster = [
    { pane: "lead-a", status: "idle" as const, conversation: "conv-a", agent: "codex" },
    { pane: "lead-b", status: "idle" as const, conversation: "conv-b", agent: "codex" },
  ];
  const fake = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] }, {
    targets: pane => `codex:${pane}`,
    conversation: () => ({ source: "codex-transcript", history_id: "conv-a", turns: [] }),
    trace: (_conn, frame) => {
      if (frame.type === "submit" && !submitAt) submitAt = performance.now();
    },
  });
  try {
    const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
      const path = new URL(String(input)).pathname;
      const wait = path.endsWith("/pane/conversation") ? Math.round(rttMs * 1.3) : rttMs;
      await delay(wait, init?.signal);
      return fetch(input, init);
    }, { preconnect: fetch.preconnect });
    const config = { url: fake.url, fetchImpl, WebSocketImpl: delayedWebSocket(rttMs) };
    let world = emptyWorld();
    await discover(initial.signal, event => { world = reduce(world, withSpeech(event, true)).model; initial.abort(); }, () => {}, undefined, { url: fake.url });
    const frames: Record<string, unknown>[] = [];
    const card = deskCard(config, {
      via: "vps",
      host: async (path, init) => {
        if (path.endsWith("/transcribe")) {
          await delay(sttMs, init?.signal);
          return transcription("Check the charts");
        }
        return fetch(fake.url + path, init);
      },
    }, focusedTerminal({ url: fake.url }, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
    e => { world = reduce(world, e).model; }, () => {}, stubEngine());
    for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);

    const leads = Object.values(world.agents).sort((a, b) => a.paneId.localeCompare(b.paneId));
    const a = leads[0]!, b = leads[1]!;
    const submitTimes: number[] = [];
    const receiptTimes: number[] = [];
    const speakMs = Math.max(500, Math.round(rttMs * 3.5));

    for (let i = 1; i <= runs; i++) {
      frames.length = 0;
      submitAt = 0;
      if (mode === "broadcast") {
        card.action({
          type: "broadcast.begin", clip_id: i,
          targets: [{ agent_key: a.key, stamp: a.previewStamp! }, { agent_key: b.key, stamp: b.previewStamp! }],
        });
      } else {
        card.action({
          type: "talk.begin", agent_key: a.key, stamp: a.previewStamp!, clip_id: i,
          ...(mode === "voiced" && { voice: "anna" as const }),
        });
      }
      // Player speaks while talk.begin / broadcast.begin pre-warms.
      await Bun.sleep(speakMs);
      const tClip = performance.now();
      card.action({ type: "voice.clip", id: i, wav: new Uint8Array(6400) });
      for (let j = 0; !frames.some(f => f.type === "voice.end") && j < 4000; j++) await Bun.sleep(2);
      const end = frames.find(f => f.type === "voice.end");
      assert.equal(end?.error, "", `${label} run ${i} failed: ${JSON.stringify(end)}`);
      const tEnd = performance.now();
      assert(submitAt >= tClip, `${label} submit timestamp missing`);
      submitTimes.push(submitAt - tClip);
      receiptTimes.push(tEnd - tClip);
    }
    submitTimes.sort((x, y) => x - y);
    receiptTimes.sort((x, y) => x - y);
    const med = (arr: number[]) => arr[Math.floor(arr.length / 2)]!.toFixed(0);
    console.log(`${label.padEnd(40)} submit_p50=${med(submitTimes).padStart(4)}ms  receipt_p50=${med(receiptTimes).padStart(4)}ms  (n=${runs})`);
  } finally {
    owner.abort();
    await fake.close();
  }
}

async function measureLocalStt() {
  const backend = localBackend();
  if (!availableLocal() || !backend) {
    console.log("local-stt: not installed (skipping live STT timing)");
    return;
  }
  const files = ["stars.wav", "ready.wav", "desk.wav"] as const;
  const label = backend === "server" ? "local-stt (warm server)" : "local-stt (cli fallback)";
  if (backend === "server") {
    wakeLocal();
    const firstWav = await Bun.file(`${import.meta.dir}/stars.wav`).bytes();
    // Warm up once (mirrors pressing V #1 ahead of V #2).
    await transcribeLocal(firstWav);
  }
  for (const name of files) {
    const wav = await Bun.file(`${import.meta.dir}/${name}`).bytes();
    const times: number[] = [];
    for (let i = 0; i < 3; i++) {
      const t0 = performance.now();
      const text = await transcribeLocal(wav);
      assert(text.length > 0);
      times.push(performance.now() - t0);
    }
    times.sort((x, y) => x - y);
    console.log(`${label} ${name.padEnd(16)} p50=${times[1]!.toFixed(1).padStart(6)}ms`);
  }
  await stopLocal();
}

const rtt = Number(process.env.OVIS_BENCH_RTT_MS ?? 160);
const stt = Number(process.env.OVIS_BENCH_STT_MS ?? 100);
console.log(`Simulated host RTT=${rtt}ms, STT=${stt}ms (ws handshake=${Math.round(rtt * 2.5)}ms):`);
await measureScenario("voiced V (roaming)", rtt, stt, "voiced");
await measureScenario("unvoiced V (muted)", rtt, stt, "unvoiced");
await measureScenario("broadcast Alt+V (2 leads)", rtt, stt, "broadcast");
await measureLocalStt();
