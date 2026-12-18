import { expect, test } from "bun:test";
import { emptyWorld, reduce, type RosterRow } from "../../src/model";
import { machine, row } from "./roster";

function project(change: Partial<RosterRow>) {
  const before = emptyWorld();
  const result = reduce(before, { kind: "snapshot", machines: [machine([row(change)])], at: 0 });
  expect(before).toEqual(emptyWorld());
  const agent = Object.values(result.model.agents)[0]!;
  expect(result.patch).toMatchObject({ baseRev: 0, rev: 1 });
  expect(result.patch.ops).toContainEqual({ op: "put", collection: "agents", key: agent.key, value: agent });
  return agent;
}

test("an unconfirmed occupant keeps the host's reason but no send target", () => {
  const refusal = { code: "unverified", message: "Select a conversation first" };
  expect(project({ target: null, targetRefusal: refusal, displayLabel: "Desk agent" })).toMatchObject({
    key: "term:local:p1", keyKind: "term", label: "Terminal", target: null, refusal,
    capabilities: { send: false, view: true },
  });
});

test("only a matching confirmed selection can send, independently of observer attach", () => {
  const target = row().target!;
  expect(project({})).toMatchObject({
    key: "conv:local:orbit", keyKind: "conv", label: "Codex", target,
    capabilities: { send: true, view: true, speak: false, dictate: false },
  });
  expect(project({ displayLabel: "Desk agent" }).label).toBe("Desk agent");
  for (const mismatch of [{ paneId: "p2" }, { machineId: "remote" }, { binding: "" }]) {
    expect(project({ target: { ...target, ...mismatch } }).target).toBeNull();
  }
  expect(project({ targetRefusal: { code: "busy", message: "Busy" } }).capabilities.send).toBe(false);
  expect(project({ session: null, conversationId: "verified" }).key).toBe("conv:local:verified");
  const model = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [{
    ...machine([row()]), drive: false, observeAck: false, speechReachable: true, voiceConfigured: true,
  }] }).model;
  expect(model.agents["conv:local:orbit"]!.capabilities).toMatchObject({
    send: false, view: false, speak: true, dictate: true,
  });
});
