import assert from "node:assert/strict";
import { deskCard } from "../../src/ipc/card";
import { emptyWorld, reduce } from "../../src/model";
import { deskActivity } from "../../src/ovis/activity";
import { discover } from "../../src/ovis/discovery";
import { deskPreviews } from "../../src/ovis/preview";
import { focusedOvisTerminal as focusedTerminal } from "../fake-ovis/focused-terminal";
import { speechEngine } from "../../src/voice/engine";
import { startFakeOvis } from "../fake-ovis";
import { speech } from "../fake-ovis/voice";
import { stubEngine, withSpeech } from "./fake-engine";

// End-to-end read-aloud speech latency across early answers (lead + helper),
// final replies (warm, cold, and flush-lag retries), and R replay (cached + miss).
// Uses real Pocket TTS when installed unless OVIS_BENCH_STUB_TTS=1 is set.

type Profile = { name: string; passiveMs: number; convMs: number; wsOneWayMs: number; flushLagMs: number };
const PROFILES: Profile[] = [
  { name: "VPS (85ms passive / 110ms conv)", passiveMs: 85, convMs: 110, wsOneWayMs: 42, flushLagMs: 360 },
  { name: "Peer PC (160ms passive / 165ms conv)", passiveMs: 160, convMs: 165, wsOneWayMs: 80, flushLagMs: 560 },
];

const turn = (role: string, text: string, ts: string) => ({ role, ts, parts: [{ kind: "text", text }] });
const sleep = (ms: number) => new Promise<void>(resolve => setTimeout(resolve, ms));
const median = (xs: number[]) => [...xs].sort((a, b) => a - b)[Math.floor(xs.length / 2)]!;

async function runProfile(profile: Profile, runs: number) {
  const realEngine = process.env.OVIS_BENCH_STUB_TTS !== "1" && speechEngine().installed();
  console.log(`\n=== ${profile.name} (${realEngine ? "real Pocket TTS" : "stub TTS"}) ===`);
  const results: Record<string, number[]> = {
    early_lead_after_300ms: [],
    early_lead_after_1600ms: [],
    early_helper_after_300ms: [],
    final_flushed_warm: [],
    final_flushed_cold: [],
    final_flush_lag_retry: [],
    replay_cached_warm: [],
    replay_cached_cold: [],
    replay_miss_cold_helper: [],
  };

  for (let r = 0; r < runs; r++) {
    let leadTurns: unknown[] = [turn("user", "Earlier?", "1"), turn("assistant", "Earlier answer.", "2")];
    let helperTurns: unknown[] = [turn("user", "Earlier?", "1"), turn("assistant", "Helper earlier answer.", "2")];
    let finishSeq = 0;

    const fake = await startFakeOvis({
      runtime: "hc",
      steps: [{
        at_ms: 0,
        roster: [
          { pane: "lead", status: "idle", conversation: "c-lead", agent: "claude" },
          { pane: "helper", status: "idle", conversation: "c-helper", agent: "claude", parent_pane_id: "lead" },
        ],
      }],
    });

    const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
      const url = new URL(String(input));
      const waitMs = url.pathname.includes("conversation") ? profile.convMs
        : url.pathname.includes("session/passive") ? profile.passiveMs
        : 20;
      await sleep(waitMs);
      init?.signal?.throwIfAborted();
      if (url.pathname === "/api/pane/conversation") {
        const pane = url.searchParams.get("pane_id");
        const body = JSON.stringify({
          source: "claude-transcript",
          history_id: pane === "helper" ? "c-helper" : "c-lead",
          turns: pane === "helper" ? helperTurns : leadTurns,
        });
        const etag = `"${Bun.hash(body)}"`;
        if (new Headers(init?.headers).get("if-none-match") === etag) {
          return new Response(null, { status: 304, headers: { etag } });
        }
        return new Response(body, { headers: { "content-type": "application/json", etag } });
      }
      return fetch(input, init);
    }, { preconnect: fetch.preconnect });

    const owner = new AbortController();
    const config = { url: fake.url, fetchImpl };
    let world = emptyWorld();
    const initial = new AbortController();
    await discover(initial.signal, ev => { world = reduce(world, withSpeech(ev)).model; initial.abort(); }, () => {}, undefined, config);

    const liveEngine = realEngine ? speechEngine() : undefined;
    const engine = liveEngine ?? stubEngine(() => speech());
    const stopEngine = () => liveEngine?.stop() ?? Promise.resolve();
    const frames: Record<string, unknown>[] = [];
    let firstPcmAt = 0;
    let firstPcmWaiter: (() => void) | undefined;
    const resetPcm = () => { firstPcmAt = 0; };
    const waitFirstPcm = (label: string) => new Promise<number>((resolve, reject) => {
      if (firstPcmAt) return resolve(firstPcmAt);
      const timer = setTimeout(() => {
        firstPcmWaiter = undefined;
        reject(new Error(`timeout waitFirstPcm(${label})`));
      }, 10000);
      firstPcmWaiter = () => { clearTimeout(timer); resolve(firstPcmAt); };
    });
    const waitReplyDone = async (confirmId: string, expectMore = false) => {
      for (let i = 0; i < 600; i++) {
        if (frames.some(f => f.type === "voice.reply.text" && f.confirm_id === confirmId && f.final && Boolean(f.more) === expectMore)) return;
        await sleep(10);
      }
      throw new Error(`timeout waiting for reply done ${confirmId}`);
    };

    const preview = deskPreviews(config, f => frames.push(f), owner.signal, () => world);
    let cardRef: ReturnType<typeof deskCard> | undefined;
    const activity = deskActivity(
      config,
      f => frames.push(f),
      owner.signal,
      () => world,
      (key, kind) => { preview.notify(key); cardRef?.notify(key, kind); },
      () => cardRef?.speechWatch(),
    );
    const card = cardRef = deskCard(
      config,
      { via: "vps", host: (path, init) => fetch(fake.url + path, init) },
      focusedTerminal(config, () => {}, () => false),
      f => frames.push(f),
      owner.signal,
      () => world,
      ev => { world = reduce(world, ev).model; },
      () => {
        if (!firstPcmAt) {
          firstPcmAt = performance.now();
          const wake = firstPcmWaiter;
          firstPcmWaiter = undefined;
          wake?.();
        }
      },
      engine,
      undefined,
      preview.shared,
      () => activity(),
    );
    for (let i = 0; !card.enabled && i < 100; i++) await sleep(5);
    activity();
    await sleep(100);

    const byPane = (pane: string) => Object.values(world.agents).find(a => a.paneId === pane)!;
    const emitStatus = (pane: string, agent_status: "working" | "done" | "idle", finish_id?: number) => {
      const frame = { type: "pane-status" as const, pane_id: pane, agent_status, ...(finish_id !== undefined && { finish_id }) };
      fake.emit(frame);
      world = reduce(world, { kind: "frame", at: Math.floor(performance.now()), machineId: "local", frame }).model;
      card.sync();
      activity();
    };
    const emitConvChanged = (pane: string, sig: string) => {
      setTimeout(() => fake.emit({ type: "conversation-changed", pane_id: pane, signature: sig }), profile.wsOneWayMs);
    };
    let clipSeq = 1;
    async function doTalk(pane: string, voice: "anna" | "george" = "anna") {
      const agent = byPane(pane);
      const clip_id = clipSeq++;
      frames.length = 0;
      card.action({ type: "talk.begin", agent_key: agent.key, stamp: agent.previewStamp!, clip_id, voice });
      card.action({ type: "voice.clip", id: clip_id, wav: new Uint8Array(6400) });
      for (let i = 0; i < 400 && !frames.some(f => f.type === "voice.end" && f.clip_id === clip_id); i++) await sleep(5);
      const end = frames.find(f => f.type === "voice.end" && f.clip_id === clip_id);
      assert.equal(end?.error, "", `talk failed: ${JSON.stringify(end)}`);
      return `talk-${clip_id}`;
    }

    try {
      await preview({ id: "init-lead", agent_key: byPane("lead").key });

      await stopEngine();
      resetPcm();
      let t0 = performance.now();
      card.action({ type: "speech.replay", agent_key: byPane("lead").key, stamp: byPane("lead").previewStamp!, confirm_id: `rcold-${r}`, voice: "anna" });
      results.replay_cached_cold!.push((await waitFirstPcm("replay_cached_cold")) - t0);
      await waitReplyDone(`rcold-${r}`);

      resetPcm();
      t0 = performance.now();
      card.action({ type: "speech.replay", agent_key: byPane("lead").key, stamp: byPane("lead").previewStamp!, confirm_id: `rwarm-${r}`, voice: "anna" });
      results.replay_cached_warm!.push((await waitFirstPcm("replay_cached_warm")) - t0);
      await waitReplyDone(`rwarm-${r}`);

      await stopEngine();
      resetPcm();
      t0 = performance.now();
      card.action({ type: "speech.replay", agent_key: byPane("helper").key, stamp: byPane("helper").previewStamp!, confirm_id: `rmiss-${r}`, voice: "george" });
      results.replay_miss_cold_helper!.push((await waitFirstPcm("replay_miss_cold_helper")) - t0);
      await waitReplyDone(`rmiss-${r}`);

      {
        const cid = await doTalk("lead");
        emitStatus("lead", "working");
        leadTurns = [...leadTurns, turn("user", "Chart the southern sky", String(Date.now())),
          { role: "assistant", ts: String(Date.now() + 1), parts: [{ kind: "text", phase: "final_answer", text: "Everything passed and the build is green." }] }];
        resetPcm();
        t0 = performance.now();
        emitStatus("lead", "done", ++finishSeq);
        results.final_flushed_warm!.push((await waitFirstPcm("final_flushed_warm")) - t0);
        await waitReplyDone(cid);
        emitStatus("lead", "idle");
      }

      {
        const cid = await doTalk("lead");
        emitStatus("lead", "working");
        await stopEngine();
        leadTurns = [...leadTurns, turn("user", "Chart the southern sky", String(Date.now())),
          { role: "assistant", ts: String(Date.now() + 1), parts: [{ kind: "text", phase: "final_answer", text: "Long task finished." }] }];
        resetPcm();
        t0 = performance.now();
        emitStatus("lead", "done", ++finishSeq);
        results.final_flushed_cold!.push((await waitFirstPcm("final_flushed_cold")) - t0);
        await waitReplyDone(cid);
        emitStatus("lead", "idle");
      }

      {
        const cid = await doTalk("lead");
        emitStatus("lead", "working");
        await sleep(50);
        resetPcm();
        t0 = performance.now();
        emitStatus("lead", "done", ++finishSeq);
        setTimeout(() => {
          leadTurns = [...leadTurns, turn("user", "Chart the southern sky", String(Date.now())),
            { role: "assistant", ts: String(Date.now() + 1), parts: [{ kind: "text", phase: "final_answer", text: "Flushed final reply arrived." }] }];
          emitConvChanged("lead", `flush-${r}`);
        }, profile.flushLagMs);
        results.final_flush_lag_retry!.push((await waitFirstPcm("final_flush_lag_retry")) - t0);
        await waitReplyDone(cid);
        emitStatus("lead", "idle");
      }

      {
        const cid = await doTalk("lead");
        emitStatus("lead", "working");
        await sleep(300);
        resetPcm();
        t0 = performance.now();
        leadTurns = [...leadTurns, turn("user", "Chart the southern sky", String(Date.now())),
          { role: "assistant", ts: String(Date.now() + 1), parts: [{ kind: "text", text: "Checking the layout now." }, { kind: "tool", text: "" }] }];
        emitConvChanged("lead", `early1-${r}`);
        results.early_lead_after_300ms!.push((await waitFirstPcm("early_lead_after_300ms")) - t0);
        await waitReplyDone(cid, true);
        card.action({ type: "voice.cancel" });
        emitStatus("lead", "idle");
      }

      {
        const cid = await doTalk("lead");
        emitStatus("lead", "working");
        await sleep(1600);
        resetPcm();
        t0 = performance.now();
        leadTurns = [...leadTurns, turn("user", "Chart the southern sky", String(Date.now())),
          { role: "assistant", ts: String(Date.now() + 1), parts: [{ kind: "text", text: "Found the root cause." }, { kind: "tool", text: "" }] }];
        emitConvChanged("lead", `early2-${r}`);
        results.early_lead_after_1600ms!.push((await waitFirstPcm("early_lead_after_1600ms")) - t0);
        await waitReplyDone(cid, true);
        card.action({ type: "voice.cancel" });
        emitStatus("lead", "idle");
      }

      {
        const cid = await doTalk("helper", "george");
        emitStatus("helper", "working");
        await sleep(300);
        resetPcm();
        t0 = performance.now();
        helperTurns = [...helperTurns, turn("user", "Chart the southern sky", String(Date.now())),
          { role: "assistant", ts: String(Date.now() + 1), parts: [{ kind: "text", text: "Helper checking the files." }, { kind: "tool", text: "" }] }];
        emitConvChanged("helper", `early-h-${r}`);
        results.early_helper_after_300ms!.push((await waitFirstPcm("early_helper_after_300ms")) - t0);
        await waitReplyDone(cid, true);
        card.action({ type: "voice.cancel" });
        emitStatus("helper", "idle");
      }
    } finally {
      owner.abort();
      await stopEngine();
      await fake.close();
    }
  }

  for (const [k, vals] of Object.entries(results)) {
    console.log(`  ${k.padEnd(26)} p50=${median(vals).toFixed(0).padStart(5)} ms  runs=[${vals.map(v => v.toFixed(0)).join(", ")}]`);
  }
}

const runs = Math.max(1, Number(process.env.OVIS_BENCH_RUNS ?? 3));
for (const profile of PROFILES) await runProfile(profile, runs);
