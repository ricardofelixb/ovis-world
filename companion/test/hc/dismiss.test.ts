import { expect, test } from "bun:test";
import { connectHc } from "../../src/hc/client";
import { hcHire } from "../../src/hc/hire";
import { HcRoster, type Terminal } from "../../src/hc/roster";
import { emptyWorld, reduce } from "../../src/model";
import { fakeHc, rpc, rpcError } from "../fake-hc";

const terminal = (address: string, created_ms: number): Terminal => ({ address, created_ms, state: "live", argv: ["pi"], cwd: "/tmp" });

test.each(["unchanged", "resting", "restarted", "replaced in roster", "wrong address", "shell", "different harness", "lost", "unavailable", "not_found"])("dismiss requires a verified live binding (%s)", async scenario => {
  const closed = ["unchanged", "resting"].includes(scenario);
  const attempted = closed || ["lost", "unavailable", "not_found"].includes(scenario);
  let world = emptyWorld();
  const local = terminal("t7", 100), remote = terminal("sky/t7", 100);
  const roster = new HcRoster("local", "Local", event => { world = reduce(world, event, { readOnly: true }).model; });
  const resting = { ...remote, foreground: { name: "bash", argv: ["bash", "/tmp/alma-rest.sh"] } };
  roster.start({ seq: 0, terminals: [local, scenario === "resting" ? resting : remote] }, [{ name: "sky", state: "connected" }]);
  const hc = await fakeHc({ onCall({ method, id }, peer) {
    if (method === "terminal.get") {
      if (scenario === "replaced in roster") roster.apply({ seq: 1, type: "restarted", terminal: remote.address, data: { ...remote, created_ms: 200 } });
      const foreground = scenario === "shell" ? "sh" : scenario === "different harness" ? "codex" : undefined;
      const current = foreground ? { ...remote, foreground: { name: foreground, argv: [foreground] } }
        : scenario === "resting" ? resting : remote;
      peer.write(rpc(id, scenario === "restarted" ? { ...remote, created_ms: 200 } : scenario === "wrong address" ? local : current));
    } else if (method === "terminal.kill") {
      if (scenario === "lost") peer.destroy();
      else if (scenario === "unavailable" || scenario === "not_found") peer.write(rpcError(id, scenario));
      else peer.write(rpc(id, { ...remote, state: "finished" }));
    } else return;
    return true;
  } });
  const signal = AbortSignal.timeout(2000);
  const client = await connectHc({ kind: "socket", path: hc.path }, signal);
  try {
    const agent = world.agents["conv:sky:t7"]!;
    const actions = hcHire(() => ({ client, roster }), () => world);
    expect(await actions.dismiss(signal, agent, () => world.agents[agent.key]?.terminalId === agent.terminalId)).toBe(
      closed ? "closed" : ["lost", "unavailable"].includes(scenario) ? "unknown" : "unavailable");
    expect(hc.calls.slice(1).map(c => [c.method, c.params])).toEqual([
      ["terminal.get", { terminal: "sky/t7" }],
      ...(attempted ? [["terminal.kill", { terminal: "sky/t7" }]] : []),
    ]);
  } finally { client.close(); await hc.close(); }
});
