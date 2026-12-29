import { expect, test } from "bun:test";
import { deskCard } from "../../src/ipc/card";
import { emptyWorld, reduce } from "../../src/model";
import { discover } from "../../src/ovis/discovery";
import { focusedOvisTerminal as focusedTerminal } from "../fake-ovis/focused-terminal";
import { startFakeOvis } from "../fake-ovis";
import { transcription } from "../fake-ovis/voice";
import { stubEngine, withSpeech } from "./fake-engine";

async function fixture(options: {
  speechInstalled?: boolean;
  sendError?: "input_draft" | "outcome_unknown" | "pending_target_changed" | "session_target_unsupported";
  promptPane?: string;
  drive?: boolean;
  driftPane?: string;
  transcribeHook?: () => void;
  transcribeFail?: boolean;
  holdPrompt?: (pane: string) => Promise<void>;
  beforeSubmitReceipt?: () => Promise<void>;
} = {}) {
  const { speechInstalled = false, sendError, promptPane, driftPane, transcribeHook, transcribeFail, holdPrompt, beforeSubmitReceipt } = options;
  let drive = options.drive ?? true;
  let drifted = false;
  const owner = new AbortController();
  const initial = new AbortController();
  const agentKind = driftPane ? "pi" : "codex";
  const roster = [
    { pane: "lead-a", status: "idle", conversation: "conv-a", agent: agentKind },
    { pane: "lead-b", status: "working", conversation: "conv-b", agent: agentKind },
    { pane: "helper-a", status: "idle", conversation: "conv-h", agent: agentKind, parent_pane_id: "lead-a" },
    { pane: "lead-c", status: "idle", conversation: "conv-c", agent: agentKind },
  ] as const;
  const fake = await startFakeOvis({
    runtime: "hc",
    steps: [
      { at_ms: 0, roster: [...roster] },
      ...(sendError ? [{ at_ms: 0, send_error: sendError }] : []),
      { at_ms: 1, prompt: { pane: promptPane ?? "lead-c", question: "Proceed?" } },
      { at_ms: 2, roster: [roster[0], { ...roster[1], conversation: "conv-b-new" }, roster[2], roster[3]] },
    ],
  }, {
    role: () => drive ? "drive" : "watch",
    targets: pane => (drifted && pane === driftPane) ? "codex:drifted" : `codex:${pane}`,
    beforeSubmitReceipt,
  });
  const passiveReads: string[] = [];
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    if (url.pathname.endsWith("/session/passive")) passiveReads.push(url.pathname);
    if (holdPrompt && url.pathname.endsWith("/pane/prompt")) {
      const pane = url.searchParams.get("pane_id") ?? "";
      await holdPrompt(pane);
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  const config = { url: fake.url, fetchImpl };
  let world = emptyWorld();
  await discover(initial.signal, event => {
    world = reduce(world, withSpeech(event, speechInstalled)).model;
    initial.abort();
  }, () => {}, undefined, config);
  const frames: Record<string, unknown>[] = [];
  let transcribes = 0;
  const engine = stubEngine(() => { throw Error("broadcast must never call TTS"); }, () => speechInstalled);
  const card = deskCard(config, {
    via: "vps",
    host: async (path, init) => {
      if (path.endsWith("transcribe")) {
        transcribes++;
        transcribeHook?.();
        if (transcribeFail) return new Response("boom", { status: 500 });
        if (promptPane) fake.advance(1);
        if (driftPane) drifted = true;
        return transcription("heads up");
      }
      return fetch(fake.url + path, init);
    },
  }, focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
  e => { world = reduce(world, e).model; }, () => {}, engine);
  for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
  passiveReads.length = 0;

  const byPane = (pane: string) => Object.values(world.agents).find(a => a.paneId === pane)!;
  const setBlocked = (pane: string, pending: boolean) => {
    const a = byPane(pane);
    world = reduce(world, { kind: "prompt", at: Math.floor(performance.now()), machineId: a.machineId, paneId: pane, pending }).model;
    card.sync();
  };
  async function waitEnd() {
    for (let i = 0; !frames.some(f => f.type === "voice.end") && i < 200; i++) await Bun.sleep(5);
    return frames.splice(frames.findIndex(f => f.type === "voice.end"), 1)[0];
  }
  const submits = () => fake.log.frames.filter(f => f.type === "submit");
  const setDrive = (on: boolean) => { drive = on; };
  return { fake, card, frames, byPane, setBlocked, waitEnd, submits, setDrive, passiveReads, get transcribes() { return transcribes; },
    async close() { owner.abort(); await fake.close(); } };
}

test("broadcast fans one transcription out silently to leads even without voices installed", async () => {
  const f = await fixture({ speechInstalled: false });
  try {
    const a = f.byPane("lead-a"), b = f.byPane("lead-b");
    f.card.action({
      type: "broadcast.begin", clip_id: 1,
      targets: [{ agent_key: a.key, stamp: a.previewStamp! }, { agent_key: b.key, stamp: b.previewStamp! }],
    });
    f.card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    const end = await f.waitEnd();
    expect(end).toEqual({ type: "voice.end", clip_id: 1, error: "", sent: 2, skipped: 0 });
    expect(f.transcribes).toBe(1);
    expect(f.submits().map(s => s.pane_id).sort()).toEqual(["lead-a", "lead-b"]);
    expect(f.frames.some(fr => fr.type === "voice.reply.text")).toBe(false);
    // Two targets on the same machine share one passive snapshot read during broadcast verification.
    expect(f.passiveReads).toHaveLength(1);
  } finally {
    await f.close();
  }
});

test("broadcast skips helpers and rejects when no valid leads remain", async () => {
  const f = await fixture();
  try {
    const a = f.byPane("lead-a"), h = f.byPane("helper-a");
    f.card.action({
      type: "broadcast.begin", clip_id: 2,
      targets: [{ agent_key: a.key, stamp: a.previewStamp! }, { agent_key: h.key, stamp: h.previewStamp! }],
    });
    f.card.action({ type: "voice.clip", id: 2, wav: new Uint8Array(6400) });
    const end = await f.waitEnd();
    expect(end).toEqual({ type: "voice.end", clip_id: 2, error: "", sent: 1, skipped: 1 });
    expect(f.submits().map(s => s.pane_id)).toEqual(["lead-a"]);

    f.card.action({
      type: "broadcast.begin", clip_id: 3,
      targets: [{ agent_key: h.key, stamp: h.previewStamp! }],
    });
    const empty = await f.waitEnd();
    expect(empty).toEqual({ type: "voice.end", clip_id: 3, error: "No available agents." });
  } finally {
    await f.close();
  }
});

test("broadcast skips a pane that became blocked mid-recording while delivering to siblings", async () => {
  const f = await fixture({ promptPane: "lead-c" });
  try {
    const a = f.byPane("lead-a"), c = f.byPane("lead-c");
    f.card.action({
      type: "broadcast.begin", clip_id: 4,
      targets: [{ agent_key: a.key, stamp: a.previewStamp! }, { agent_key: c.key, stamp: c.previewStamp! }],
    });
    f.card.action({ type: "voice.clip", id: 4, wav: new Uint8Array(6400) });
    const end = await f.waitEnd();
    expect(end).toEqual({ type: "voice.end", clip_id: 4, error: "", sent: 1, skipped: 1 });
    expect(f.submits().map(s => s.pane_id)).toEqual(["lead-a"]);
  } finally {
    await f.close();
  }
});

test("broadcast skips a sibling with target drift error without aborting others", async () => {
  const f = await fixture({ driftPane: "lead-b" });
  try {
    const a = f.byPane("lead-a"), b = f.byPane("lead-b");
    f.card.action({
      type: "broadcast.begin", clip_id: 5,
      targets: [{ agent_key: a.key, stamp: a.previewStamp! }, { agent_key: b.key, stamp: b.previewStamp! }],
    });
    f.card.action({ type: "voice.clip", id: 5, wav: new Uint8Array(6400) });
    const end = await f.waitEnd();
    expect(end).toEqual({ type: "voice.end", clip_id: 5, error: "", sent: 1, skipped: 1 });
  } finally {
    await f.close();
  }
});

test("broadcast reports input_draft error when every target fails", async () => {
  const f = await fixture({ sendError: "input_draft" });
  try {
    const a = f.byPane("lead-a"), b = f.byPane("lead-b");
    f.card.action({
      type: "broadcast.begin", clip_id: 6,
      targets: [{ agent_key: a.key, stamp: a.previewStamp! }, { agent_key: b.key, stamp: b.previewStamp! }],
    });
    f.card.action({ type: "voice.clip", id: 6, wav: new Uint8Array(6400) });
    const end = await f.waitEnd();
    expect(end).toEqual({
      type: "voice.end", clip_id: 6, error: "Unsent draft. Clear it at the desk first.", sent: 0, skipped: 2,
    });
  } finally {
    await f.close();
  }
});

test("broadcast returns drive permission error when drive is lost before delivery", async () => {
  const f = await fixture();
  try {
    const a = f.byPane("lead-a");
    f.card.action({
      type: "broadcast.begin", clip_id: 7,
      targets: [{ agent_key: a.key, stamp: a.previewStamp! }],
    });
    f.setDrive(false);
    f.card.action({ type: "voice.clip", id: 7, wav: new Uint8Array(6400) });
    const end = await f.waitEnd();
    expect(end).toEqual({
      type: "voice.end", clip_id: 7, error: "Drive permission required.", sent: 0, skipped: 1,
    });
    expect(f.submits()).toEqual([]);
  } finally {
    await f.close();
  }
});

test("voice.cancel drops an active broadcast before delivery", async () => {
  const f = await fixture();
  try {
    const a = f.byPane("lead-a");
    f.card.action({
      type: "broadcast.begin", clip_id: 8,
      targets: [{ agent_key: a.key, stamp: a.previewStamp! }],
    });
    f.card.action({ type: "voice.cancel" });
    f.card.action({ type: "voice.clip", id: 8, wav: new Uint8Array(6400) });
    const end = await f.waitEnd();
    expect(end?.error).toBeTruthy();
    expect(f.submits()).toEqual([]);
  } finally {
    await f.close();
  }
});

test("target pruned by sync stays skipped even if it clears before send", async () => {
  const f = await fixture();
  try {
    const a = f.byPane("lead-a"), b = f.byPane("lead-b");
    f.card.action({
      type: "broadcast.begin", clip_id: 9,
      targets: [{ agent_key: a.key, stamp: a.previewStamp! }, { agent_key: b.key, stamp: b.previewStamp! }],
    });
    f.setBlocked("lead-b", true);
    f.setBlocked("lead-b", false);
    f.card.action({ type: "voice.clip", id: 9, wav: new Uint8Array(6400) });
    const end = await f.waitEnd();
    expect(end).toEqual({ type: "voice.end", clip_id: 9, error: "", sent: 1, skipped: 1 });
    expect(f.submits().map(s => s.pane_id)).toEqual(["lead-a"]);
  } finally {
    await f.close();
  }
});

test("broadcast.drop permanently removes a recipient before send", async () => {
  const f = await fixture();
  try {
    const a = f.byPane("lead-a"), b = f.byPane("lead-b");
    f.card.action({
      type: "broadcast.begin", clip_id: 10,
      targets: [{ agent_key: a.key, stamp: a.previewStamp! }, { agent_key: b.key, stamp: b.previewStamp! }],
    });
    f.card.action({ type: "broadcast.drop", clip_id: 10, agent_key: b.key });
    f.card.action({ type: "voice.clip", id: 10, wav: new Uint8Array(6400) });
    const end = await f.waitEnd();
    expect(end).toEqual({ type: "voice.end", clip_id: 10, error: "", sent: 1, skipped: 1 });
    expect(f.submits().map(s => s.pane_id)).toEqual(["lead-a"]);
  } finally {
    await f.close();
  }
});

test("target pruned while host check is open never receives submit even if cleared before release", async () => {
  const entered = Promise.withResolvers<void>();
  const release = Promise.withResolvers<void>();
  const f = await fixture({
    holdPrompt: async pane => {
      if (pane === "lead-b") {
        entered.resolve();
        await release.promise;
      }
    },
  });
  try {
    const a = f.byPane("lead-a"), b = f.byPane("lead-b");
    f.card.action({
      type: "broadcast.begin", clip_id: 11,
      targets: [{ agent_key: a.key, stamp: a.previewStamp! }, { agent_key: b.key, stamp: b.previewStamp! }],
    });
    f.card.action({ type: "voice.clip", id: 11, wav: new Uint8Array(6400) });
    await entered.promise;
    f.setBlocked("lead-b", true);
    f.setBlocked("lead-b", false);
    release.resolve();
    const end = await f.waitEnd();
    expect(end).toEqual({ type: "voice.end", clip_id: 11, error: "", sent: 1, skipped: 1 });
    expect(f.submits().map(s => s.pane_id)).toEqual(["lead-a"]);
  } finally {
    release.resolve();
    await f.close();
  }
});

test("target blocked after dispatch before receipt keeps sent + skipped equal to total", async () => {
  const release = Promise.withResolvers<void>();
  let hits = 0;
  const bothDispatched = Promise.withResolvers<void>();
  const f = await fixture({
    beforeSubmitReceipt: async () => {
      hits++;
      if (hits === 2) bothDispatched.resolve();
      await release.promise;
    },
  });
  try {
    const a = f.byPane("lead-a"), b = f.byPane("lead-b");
    f.card.action({
      type: "broadcast.begin", clip_id: 12,
      targets: [{ agent_key: a.key, stamp: a.previewStamp! }, { agent_key: b.key, stamp: b.previewStamp! }],
    });
    f.card.action({ type: "voice.clip", id: 12, wav: new Uint8Array(6400) });
    await bothDispatched.promise;
    f.setBlocked("lead-b", true);
    release.resolve();
    const end = await f.waitEnd();
    expect(end).toEqual({ type: "voice.end", clip_id: 12, error: "", sent: 2, skipped: 0 });
    expect(f.submits().map(s => s.pane_id).sort()).toEqual(["lead-a", "lead-b"]);
  } finally {
    release.resolve();
    await f.close();
  }
});

test("failed transcription closes all pre-warmed broadcast submit sockets", async () => {
  const f = await fixture({ transcribeFail: true });
  try {
    const a = f.byPane("lead-a"), b = f.byPane("lead-b");
    f.card.action({
      type: "broadcast.begin", clip_id: 13,
      targets: [{ agent_key: a.key, stamp: a.previewStamp! }, { agent_key: b.key, stamp: b.previewStamp! }],
    });
    for (let i = 0; f.fake.connections() < 2 && i < 100; i++) await Bun.sleep(5);
    expect(f.fake.connections()).toBe(2);
    f.card.action({ type: "voice.clip", id: 13, wav: new Uint8Array(6400) });
    const end = await f.waitEnd();
    expect(end?.error).toBeTruthy();
    for (let i = 0; f.fake.connections() > 0 && i < 100; i++) await Bun.sleep(5);
    expect(f.fake.connections()).toBe(0);
  } finally {
    await f.close();
  }
});
