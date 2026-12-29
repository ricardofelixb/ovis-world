import { expect, test } from "bun:test";
import { createHttpTransport, createNativeClient } from "../../src/ovis/sdk";
import { emptyWorld, reduce } from "../../src/model";
import { focusedOvisTerminal as focusedTerminal } from "../fake-ovis/focused-terminal";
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
  expect(project({ parent_pane_id: "parent", session: null }).capabilities.send).toBeTrue();
  for (const change of [{ terminalId: "" }, { target: null }]) {
    expect(project({ ...change, session: null }).capabilities.send).toBeFalse();
  }
});

for (const change of ["held", "role", "shell", "terminal", "selection", "unavailable"]) {
  test(`an authorized terminal rechecks ${change} immediately before insertion`, () => checkInsertion(change));
}

async function checkInsertion(change: string) {
  const host = await startFakeOvis("session-switch");
  let changed = "";
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    if (changed === "unavailable" && url.pathname === "/api/pane/prompt") return new Response(null, { status: 503 });
    if (changed === "held" && url.pathname === "/api/pane/prompt") return Response.json({ prompt: null, restored: "private" });
    if (changed === "role" && url.pathname === "/api/health") return Response.json({ auth: { authenticated: true, role: "observe" } });
    const response = await fetch(input, init);
    if (!changed || !url.pathname.startsWith("/api/session")) return response;
    const body = await response.json() as { snapshot: { panes: Record<string, unknown>[] } };
    const pane = body.snapshot.panes[0]!;
    if (changed === "shell") pane.agent = null;
    if (changed === "terminal") pane.terminal_id = "replacement";
    if (changed === "selection") Object.assign(pane.agent_session!, { selection: "replacement" });
    return Response.json(body);
  }, { preconnect: fetch.preconnect });
  const config = { url: host.url, fetchImpl };
  const terminal = focusedTerminal(config, () => {}, () => false);
  try {
    const sessions = await createNativeClient({ transport: createHttpTransport(config) }, "local").sessions.list();
    const world = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([row(sessions[0]!)])] }).model;
    const agent_key = Object.keys(world.agents)[0]!;
    terminal(world, agent_key);
    terminal.action({ type: "terminal.begin", agent_key });
    for (let i = 0; i < 200 && !terminal.inputId(agent_key); i++) await Bun.sleep(5);
    const id = terminal.inputId(agent_key)!;
    expect(id).toBeTruthy();
    changed = change;
    expect(await terminal.insert(agent_key, id, "Text", AbortSignal.timeout(1000))).toBeFalse();
    expect(host.log.frames.filter(f => f.type === "insert" || f.type === "input")).toBeEmpty();
  } finally { terminal(emptyWorld(), null); await host.close(); }
}
