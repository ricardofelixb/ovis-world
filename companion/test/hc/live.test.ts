import { expect, test } from "bun:test";
import { symlink } from "node:fs/promises";
import { basename, join } from "node:path";
import { connectHc } from "../../src/hc/client";
import { HcRoster, type Machine, type Terminal, type TerminalSnapshot } from "../../src/hc/roster";
import { hcTarget } from "../../src/platform/hc";
import { emptyWorld, reduce } from "../../src/model";

const root = process.env.OVIS_HC_LIVE_ROOT;

test.skipIf(!root)("connect: the live subscription matches terminal.list and seats only the agent", async () => {
  const { HC_SESSION, HC_SOCKET, HC_TERMINAL_ID, XDG_RUNTIME_DIR, XDG_CONFIG_HOME, XDG_STATE_HOME } = process.env;
  if (!root?.startsWith("/tmp/ovis-hc.") || HC_SESSION !== basename(root) || HC_SOCKET !== undefined || HC_TERMINAL_ID !== undefined
    || XDG_RUNTIME_DIR !== join(root, "run") || XDG_CONFIG_HOME !== join(root, "config") || XDG_STATE_HOME !== join(root, "state")) {
    throw new Error("Run this test with tools/hc-live.sh connect to isolate the core");
  }
  const target = hcTarget(undefined);
  if (target.kind !== "socket" || target.path !== join(XDG_RUNTIME_DIR, "herdr-core", `${HC_SESSION}.sock`)) {
    throw new Error("Refusing to connect outside the scratch hc session");
  }

  const sleep = Bun.which("sleep");
  if (!sleep) throw new Error("The live fixture needs sleep on PATH");
  const pi = join(root, "pi");
  await symlink(sleep, pi);
  const signal = AbortSignal.timeout(7000);
  const hc = await connectHc(target, signal);
  const fixtures: string[] = [];
  try {
    for (const command of [pi, sleep]) {
      const { address } = await hc.call<Terminal>("terminal.run", { argv: [command, "15"], cwd: root, no_parent: true }, signal);
      fixtures.push(address);
    }
    const subscribed = await hc.stream<TerminalSnapshot & { channel: number }>("events.subscribe", {}, { data() {} });
    const { machines } = await hc.call<{ machines: Machine[] }>("machine.list", {}, signal);
    const listed = await hc.call<{ terminals: Terminal[] }>("terminal.list", {}, signal);
    const dimensions = (terminals: Terminal[]) => terminals.map(({ address, cols, rows }) => ({ address, cols, rows }));
    expect(dimensions(subscribed.terminals.filter(t => t.state === "live"))).toEqual(dimensions(listed.terminals));
    expect(listed.terminals.map(t => t.address)).toEqual(fixtures);
    let world = emptyWorld();
    new HcRoster("local", hc.core.name, event => { world = reduce(world, event, { readOnly: true }).model; }).start(subscribed, machines);
    expect(Object.keys(world.agents)).toEqual([`conv:local:${fixtures[0]}`]);
  } finally {
    try { await Promise.all(fixtures.map(terminal => hc.call("terminal.kill", { terminal }, signal))); }
    finally { hc.close(); }
  }
}, 8000);
