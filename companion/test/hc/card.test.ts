import { expect, test } from "bun:test";
import { hcCard } from "../../src/hc/card";
import { connectHc } from "../../src/hc/client";
import { HcRoster, type Terminal } from "../../src/hc/roster";
import { emptyWorld, reduce, type OvisEvent } from "../../src/model";
import { fakeHc, rpc, rpcError } from "../fake-hc";
import { stubEngine, until } from "../voice/fake-engine";

const key = "conv:remote:t1", other = "conv:remote:t2", sleeping = "conv:remote:t3";
const changed = "Agent changed or unavailable. Check the desk.";
const blocked = "Resolve the prompt at the desk first.";
const unconfirmed = "Couldn't confirm delivery. Check the desk before resending.";

async function fixture({ via = "vps" as const, available = true } = {}) {
  const owner = new AbortController();
  const inserted: string[] = [], keys: unknown[] = [], frames: Record<string, unknown>[] = [];
  let world = emptyWorld(), seat = key, grant = "seat-1", transcript = "Check the map.", hostCalls = 0, tries = 0;
  let transcribeGate: Promise<unknown> | undefined;
  let putGate: Promise<unknown> | undefined;
  let sendError = "";
  const publish = (event: OvisEvent) => {
    world = reduce(world, event, { readOnly: true }).model;
    card.sync();
  };
  const roster = new HcRoster("local", "Local", publish);
  const hc = await fakeHc({ onCall({ method, id }, peer) {
    if (method === "terminal.put") {
      void Promise.resolve(putGate).then(() => {
        if (sendError) peer.write(rpcError(id, sendError));
        else peer.write(rpc(id, { path: "/tmp/hc/image.png", bytes: 4 }));
      });
      return true;
    }
    if (method === "terminal.send") {
      if (sendError === "disconnect") peer.destroy();
      else if (sendError) peer.write(rpcError(id, sendError));
      else peer.write(rpc(id, { turn: 1, status: null, started: null }));
      return true;
    }
  } });
  const client = await connectHc({ kind: "socket", path: hc.path }, owner.signal);
  const card = hcCard(() => ({ client, roster }), { via, host: async () => { hostCalls++; throw Error(); } }, {
    focusedAgent: k => k === seat ? world.agents[k] : undefined,
    inputId: k => k === seat ? grant : undefined,
    async insert(k, id, text, signal) {
      if (signal.aborted || k !== seat || id !== grant) return false;
      inserted.push(text);
      return true;
    },
    action: message => keys.push(message),
  }, frame => frames.push(frame), owner.signal, () => world, publish, () => {}, stubEngine(), undefined, {
    availableLocal: () => available,
    async transcribeLocal() { tries++; await transcribeGate; return transcript; },
  });
  const t = (address: string): Terminal => ({ address, state: "live", created_ms: 123, cwd: "/tmp", argv: ["pi"], status: { state: "idle" } });
  roster.start({ seq: 0, terminals: [t("remote/t1"), t("remote/t2"), {
    ...t("remote/t3"), foreground: { name: "sh", argv: ["sh", "/some/alma-rest.sh"] },
  }] }, [{ name: "remote", state: "connected" }]);
  let seq = 0;
  const action = card.action;
  const take = (id: number) => action({ type: "voice.clip", id, wav: new Uint8Array(0) });
  const begin = (clip_id = 1) => action({ type: "voice.begin", agent_key: seat, input_id: grant, clip_id });
  const image = (id = 1, bytes = 4) => action({ type: "image.paste", id, png: new Uint8Array(bytes) });
  const imageBegin = (clip_id = 1) => action({ type: "image.begin", agent_key: seat, input_id: grant, clip_id });
  const target = (agent_key = key) => ({ agent_key, stamp: world.agents[agent_key]!.previewStamp! });
  const talk = (clip_id = 1, k = key) => action({ type: "talk.begin", ...target(k), clip_id });
  const result = async (id = 1, kind = "voice") => {
    const found = () => frames.find(f => f.type === `${kind}.end` && f.clip_id === id);
    await until(found);
    return found();
  };
  const calls = (method: string) => hc.calls.filter(c => c.method === method).map(c => c.params);
  await Bun.sleep(0);
  return { action, begin, take, image, imageBegin, talk, target, result, calls, inserted, keys,
    ready: () => card.enabled, missing: () => card.missing, tries: () => tries, hosts: () => hostCalls,
    say: (text: string) => { transcript = text; }, transcribeGate: (pending: Promise<unknown>) => { transcribeGate = pending; },
    putGate: (pending: Promise<unknown>) => { putGate = pending; }, error: (kind: string) => { sendError = kind; },
    focus(k: string | null) { card.focus(k); seat = k ?? ""; }, rotateGrant() { grant += "-new"; card.sync(); },
    update(type: string, terminal: string, data: object) { roster.apply({ seq: ++seq, type, terminal, data }); },
    async [Symbol.asyncDispose]() { owner.abort(); await hc.close(); },
  };
}

const enter = { type: "terminal.key", agent_key: key, input_id: "seat-1", key: "Enter", text: "", shift: false, ctrl: false, alt: false } as const;

test("dictation is local with a stale hosted setting, inserts once and drops racing Enter", async () => {
  await using f = await fixture();
  f.focus(key);
  expect(f.ready()).toBe(true);
  f.begin(); f.action(enter); f.take(1); f.take(1);
  expect(await f.result()).toMatchObject({ error: "" });
  f.begin(); f.take(1);
  expect(f.inserted).toEqual(["Check the map."]);
  expect(f.tries()).toBe(1);
  expect(f.hosts()).toBe(0);
  expect(f.keys).toEqual([]);
});

test("dictation rejects orphaned clips, invalid grants and control characters", async () => {
  await using f = await fixture();
  f.focus(key);
  f.take(1); f.begin(); f.take(1);
  expect(await f.result()).toMatchObject({ error: expect.stringContaining("No active recording") });
  f.say("one\ntwo"); f.begin(2); f.take(2);
  expect(await f.result(2)).toMatchObject({ error: expect.stringContaining("line break") });
  f.say("valid"); f.begin(3); f.rotateGrant(); f.take(3);
  expect(await f.result(3)).toMatchObject({ error: expect.any(String) });
  expect(f.inserted).toEqual([]);
  expect(f.tries()).toBe(1);
});

test("dictation cannot type after blur, a blocked prompt, or cancellation", async () => {
  for (const stop of [(f: Awaited<ReturnType<typeof fixture>>) => f.focus(null),
    (f: Awaited<ReturnType<typeof fixture>>) => f.update("status", "remote/t1", { status: { state: "blocked" } }),
    (f: Awaited<ReturnType<typeof fixture>>) => f.action({ type: "voice.cancel" })]) {
    await using f = await fixture();
    f.focus(key);
    const held = Promise.withResolvers<void>();
    f.transcribeGate(held.promise);
    f.begin(); f.take(1);
    await until(() => f.tries() === 1);
    stop(f); held.resolve();
    await Bun.sleep(0);
    expect(f.inserted).toEqual([]);
  }
});

test("dictation points to the local installer when the transcriber is missing", async () => {
  await using f = await fixture({ available: false });
  f.focus(key); f.begin(); f.take(1);
  expect(f.missing()).toBe("local");
  expect(await f.result()).toMatchObject({ error: "Voice input isn't set up" });
  expect(f.hosts()).toBe(0);
});

test("image uploads once to the federated address and inserts only the mention", async () => {
  await using f = await fixture();
  f.focus(key); f.imageBegin(); f.action(enter); f.image(); f.image();
  expect(await f.result(1, "image")).toMatchObject({ error: "" });
  expect(f.calls("terminal.put")).toEqual([{ terminal: "remote/t1", name: "image.png", data: "AAAAAA==" }]);
  expect(f.inserted).toEqual(["@/tmp/hc/image.png "]);
  expect(f.calls("terminal.send")).toEqual([]);
  expect(f.keys).toEqual([]);
});

test("image rejects over 8 MB and an upload failure without typing", async () => {
  await using f = await fixture();
  f.focus(key); f.imageBegin(); f.image(1, 9 * 1024 * 1024);
  expect(await f.result(1, "image")).toMatchObject({ error: expect.stringContaining("8 MB") });
  expect(f.calls("terminal.put")).toEqual([]);
  f.error("finished"); f.imageBegin(2); f.image(2);
  expect(await f.result(2, "image")).toMatchObject({ error: "Image upload failed" });
  expect(f.inserted).toEqual([]);
});

test("image rechecks the grant after upload, and cancellation cannot authorize a late clip", async () => {
  await using f = await fixture();
  f.focus(key);
  const held = Promise.withResolvers<void>();
  f.putGate(held.promise);
  f.imageBegin(); f.image();
  await until(() => f.calls("terminal.put").length === 1);
  f.rotateGrant(); held.resolve();
  expect(await f.result(1, "image")).toMatchObject({ error: expect.stringContaining("cancelled") });
  f.imageBegin(2); f.action({ type: "image.cancel", clip_id: 2 }); f.image(2);
  f.image(3); f.imageBegin(3); f.image(3);
  expect(await f.result(3, "image")).toMatchObject({ error: expect.stringContaining("No active paste") });
  expect(f.calls("terminal.put")).toHaveLength(1);
  expect(f.inserted).toEqual([]);
});

test("talk sends without force once, even if the acknowledgement is lost", async () => {
  for (const failure of ["", "disconnect", "blocked", "not_found", "finished"]) {
    await using f = await fixture();
    f.focus(null); f.error(failure); f.talk(); f.take(1); f.take(1);
    expect(await f.result()).toMatchObject({ error: failure === "" ? "" : failure === "disconnect" ? unconfirmed : failure === "blocked" ? blocked : changed });
    f.talk(); f.take(1);
    expect(f.calls("terminal.send")).toEqual([{ terminal: "remote/t1", text: "Check the map." }]);
  }
});

test("talk refuses a sleeping Alma pane or a pane that blocks during transcription", async () => {
  await using f = await fixture();
  f.focus(null);
  f.talk(1, sleeping);
  expect(await f.result()).toMatchObject({ error: "Sit down and press Enter to wake this agent." });
  const held = Promise.withResolvers<void>();
  f.transcribeGate(held.promise); f.talk(2); f.take(2);
  await until(() => f.tries() === 1);
  f.update("status", "remote/t1", { status: { state: "blocked" } }); held.resolve();
  expect(await f.result(2)).toMatchObject({ error: blocked });
  expect(f.calls("terminal.send")).toEqual([]);
});

test("talk refuses a different harness that takes over the same terminal during transcription", async () => {
  await using f = await fixture();
  f.focus(null);
  const held = Promise.withResolvers<void>();
  f.transcribeGate(held.promise); f.talk(); f.take(1);
  await until(() => f.tries() === 1);
  f.update("status", "remote/t1", { status: { state: "idle", app: "codex" } });
  held.resolve();
  expect(await f.result()).toMatchObject({ error: changed });
  expect(f.calls("terminal.send")).toEqual([]);
});

test("broadcast sends once per surviving lead and counts sleeping, dropped and departed leads", async () => {
  await using f = await fixture();
  f.focus(null);
  const targets = [f.target(), f.target(other), f.target(sleeping)];
  f.action({ type: "broadcast.begin", clip_id: 1, targets });
  f.action({ type: "broadcast.drop", clip_id: 1, agent_key: other });
  f.take(1); f.take(1);
  expect(await f.result()).toMatchObject({ error: "", sent: 1, skipped: 2 });
  f.action({ type: "broadcast.begin", clip_id: 2, targets });
  f.update("finished", "remote/t2", {});
  f.take(2);
  expect(await f.result(2)).toMatchObject({ error: "", sent: 1, skipped: 2 });
  expect(f.calls("terminal.send")).toEqual(Array.from({ length: 2 }, () => ({ terminal: "remote/t1", text: "Check the map." })));
});
