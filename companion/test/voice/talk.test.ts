import { expect, test } from "bun:test";
import { deskCard } from "../../src/ipc/card";
import { emptyWorld, reduce } from "../../src/model";
import { discover } from "../../src/ovis/discovery";
import { focusedTerminal } from "../../src/terminal/focus";
import { startFakeOvis } from "../fake-ovis";

async function fixture(reason = "", conversation = "") {
  const owner = new AbortController(), initial = new AbortController();
  const roster = [{ pane: "parent", status: "idle", conversation: "lead" },
    { pane: "helper", status: "idle", conversation, parent_pane_id: "parent" }] as const;
  let drive = true;
  const fake = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster: [...roster] },
    ...reason === "draft" ? [{ at_ms: 0, send_error: "input_draft" as const }] : [],
    { at_ms: 1, prompt: { pane: "helper", question: reason === "approval" ? "Proceed?" : null } },
    { at_ms: 2, roster: [roster[0], { ...roster[1], conversation: "changed" }] },
  ] }, { role: () => drive ? "drive" : "watch", speech: reason !== "vanilla" });
  const config = { url: fake.url };
  let world = emptyWorld();
  await discover(initial.signal, event => { world = reduce(world, event).model; initial.abort(); }, () => {}, undefined, config);
  const frames: Record<string, unknown>[] = [];
  const card = deskCard(config, { via: "vps", host: async (path, init) => {
    if (path.endsWith("transcribe")) {
      if (reason === "approval") fake.advance(1);
      if (reason === "changed") fake.advance(2);
      if (reason === "watch") drive = false;
    }
    return fetch(fake.url + path, init);
  } }, focusedTerminal(config, () => {}, () => false), f => frames.push(f), owner.signal, () => world,
  e => { world = reduce(world, e).model; }, () => {});
  for (let i = 0; !card.enabled && i < 100; i++) await Bun.sleep(5);
  const agent = Object.values(world.agents).find(a => a.paneId === "helper")!;
  async function talk() {
    if (reason === "unknown") fake.dropSubmit();
    card.action({ type: "talk.begin", agent_key: agent.key, stamp: agent.previewStamp!, clip_id: 1 });
    card.action({ type: "voice.clip", id: 1, wav: new Uint8Array(6400) });
    for (let i = 0; !frames.length && i < 200; i++) await Bun.sleep(5);
    return frames[0];
  }
  return { agent, talk, fake, async [Symbol.asyncDispose]() { owner.abort(); await fake.close(); } };
}

test.each(["", "bound"])("standing voice can submit only to the named helper (%s)", async conversation => {
  await using f = await fixture("", conversation);
  expect(await f.talk()).toMatchObject({ type: "voice.end", clip_id: 1, error: "" });
  expect(f.fake.log.frames.filter(x => x.type === "submit")).toEqual([expect.objectContaining({
    agent_only: true, pane_id: "helper", text: "Chart the southern sky", ...(conversation && { expected_target: f.agent.target?.binding }),
  })]);
  expect(f.fake.log.frames.filter(x => x.type === "attach")).toMatchObject([{ keep_size: true, pane_id: "helper" }]);
  expect(f.fake.log.frames.some(x => ["input", "resize", "keys", "insert"].includes(x.type))).toBeFalse();
});

test.each(["vanilla", "changed", "watch", "approval", "draft", "unknown"])("refuse or report %s without retrying", async reason => {
  await using f = await fixture(reason);
  const end = await f.talk();
  expect(end?.error).toMatch(reason === "unknown" ? /check/i : reason === "draft" ? /draft/i : /\S/);
  expect(f.fake.log.frames.filter(x => x.type === "submit")).toHaveLength(Number(["draft", "unknown"].includes(reason)));
});
