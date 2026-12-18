import { expect, test } from "bun:test";
import { emptyWorld, reduce } from "../../src/model";
import { connect } from "../../src/ovis/connect";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { confirmedSender } from "../../src/ovis/send";
import { startFakeOvis } from "../fake-ovis";
import { machine, row } from "../model/roster";

function project(change: Parameters<typeof row>[0]) {
  const world = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([row(change)])] }).model;
  return Object.values(world.agents)[0]!;
}

test("verified selections need neither a conversation ID nor a path, and change on switch", () => {
  const agent = project({ session: null });
  const path = project({ session: { agent: "pi", kind: "path", source: "ovis:pi", value: "/private/session" } });
  expect(agent.capabilities.send).toBeTrue();
  expect(path.key).toBe(agent.key);
  expect(path.key).not.toContain("opaque");
  expect(JSON.stringify(path)).not.toContain("/private/");
  expect(project({ session: null, target: { ...row().target!, binding: "other" } }).key).not.toBe(agent.key);
  for (const change of [{ terminalId: "" }, { parent_pane_id: "parent" }, { target: null }]) {
    expect(project({ ...change, session: null }).capabilities.send).toBeFalse();
  }
});

test("a held input and a lost drive grant both block a card, even if the roster still allows sending", async () => {
  const host = await startFakeOvis("session-switch");
  try {
    let held = true;
    const fetchImpl = Object.assign((input: Parameters<typeof fetch>[0], init?: RequestInit) => {
      const url = new URL(input instanceof Request ? input.url : String(input));
      if (held && url.pathname === "/api/pane/prompt") return Promise.resolve(Response.json({ prompt: null, restored: "private" }));
      if (!held && url.pathname === "/api/health") return Promise.resolve(Response.json({ auth: { authenticated: true, role: "observe" } }));
      return fetch(input, init);
    }, { preconnect: fetch.preconnect });
    const sender = confirmedSender({ url: host.url, fetchImpl }, new AbortController().signal);
    const dir = await mkdtemp(`${tmpdir()}/held-`);
    try {
      await Bun.write(`${dir}/ovis-world/config.json`, JSON.stringify({ url: host.url }));
      const live = await connect("local", { XDG_CONFIG_HOME: dir });
      if (live.state !== "connected") throw Error(live.state);
      const agent = project(live.sessions[0]!);
      for (const reason of ["Not sent: send or discard the held input first.", "Read-only access"]) {
        const result = await sender.confirm({ type: "send.confirmed", agent_key: agent.key, text: "Draft", confirm_id: crypto.randomUUID(),
          target_binding: agent.target!.binding }, () => agent);
        expect(result).toMatchObject({ outcome: "refused", message: reason });
        expect(await sender.card(agent, AbortSignal.timeout(1000))).toMatchObject({ reason });
        held = false;
      }
      expect(host.log.frames).toBeEmpty();
    } finally { await rm(dir, { recursive: true }); }
  } finally { await host.close(); }
});

for (const scenario of ["session-switch", "send-errors", "prompt-card", "unconfirmed-identity"]) {
  test(`${scenario}: recheck the live selection and prompt, submit at most once per confirmation`, async () => {
    const host = await startFakeOvis(scenario);
    const dir = await mkdtemp(`${tmpdir()}/send-`);
    try {
      const sender = confirmedSender({ url: host.url }, new AbortController().signal);
      await Bun.write(`${dir}/ovis-world/config.json`, JSON.stringify({ url: host.url }));
      const live = await connect("local", { XDG_CONFIG_HOME: dir });
      if (live.state !== "connected") throw Error(live.state);
      let agent = project(live.sessions[0]!);
      const confirm = (confirm_id: string) => sender.confirm({ type: "send.confirmed", agent_key: agent.key,
        confirm_id, target_binding: agent.target?.binding ?? "fake", text: "Map the sky" }, () => agent);
      const attempts = () => host.log.frames.filter(f => f.type === "submit");
      expect(attempts()).toBeEmpty();
      if (scenario === "session-switch") {
        const original = agent;
        for (const change of [{ terminalId: "old" }, { parentKey: "parent" }, { freshness: "stale" as const }, { pendingPrompt: true }]) {
          agent = { ...original, ...change };
          expect((await confirm(crypto.randomUUID()))?.outcome).not.toBe("sent");
        }
        agent = original;
        expect(attempts()).toBeEmpty();
        const results = await Promise.all([confirm("one"), confirm("one")]);
        expect(results[0]?.outcome).toBe("sent");
        expect(attempts()).toHaveLength(1);
        host.advance(100);
        expect(await confirm("two")).toMatchObject({ outcome: "withdrawn", message: "Session changed. Not sent." });
        expect(attempts()).toHaveLength(1);
      } else if (scenario === "send-errors") {
        for (const outcome of ["withdrawn", "withdrawn", "unknown"]) {
          expect((await confirm(crypto.randomUUID()))?.outcome).toBe(outcome);
          host.advance(100);
        }
        expect(attempts()).toHaveLength(3);
      } else {
        host.advance(100);
        expect((await confirm("one"))?.outcome).not.toBe("sent");
        expect(attempts()).toBeEmpty();
      }
      for (const frame of attempts()) expect(frame.expected_target).toBe(agent.target!.binding);
    } finally { await host.close(); await rm(dir, { recursive: true }); }
  });
}
