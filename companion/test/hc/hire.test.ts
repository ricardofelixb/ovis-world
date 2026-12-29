import { expect, test } from "bun:test";
import { connectHc } from "../../src/hc/client";
import { hcHire } from "../../src/hc/hire";
import { HcRoster, type Terminal } from "../../src/hc/roster";
import { readRooms, roomOf } from "../../src/hc/rooms";
import { emptyWorld, reduce } from "../../src/model";
import { fakeHc, rpc, rpcError } from "../fake-hc";

const lead = (address: string): Terminal => ({ address, argv: ["pi"], state: "live", created_ms: 1, cwd: "/fallback" });
const exec = (output: string, code = 0) => ({ code, timed_out: false, truncated: false, stdout: Buffer.from(output).toString("base64") });
const room = { machine_id: "hc:remote", workspace_id: "lab", kind: "codex", first_message: "Set the clock" };
const folder = { machine_id: "hc:remote", cwd: "/home/user/o'neil; $HOME", kind: "pi" };
const codexPath = "/opt/agent tools/codex", piPath = "/usr/local/bin/pi";

async function fixture(run: (f: Awaited<ReturnType<typeof setup>>) => Promise<void>) {
  const f = await setup();
  try { await run(f); } finally { f.client.close(); await f.hc.close(); }
}

async function setup() {
  const state = { run: "ok", address: "remote/t9", wait: "idle", send: "ok", installed: true, folderError: false };
  const hc = await fakeHc({ onCall({ id, method, params }, peer) {
    const p = params as { on?: string; argv: string[]; terminal: string };
    if (method === "machine.exec") {
      const path = p.argv[4] ?? "";
      const listing = p.argv.length === 5;
      if (!p.on) return true; // The catalog must not wait indefinitely for this machine.
      const output = listing
        ? [folder.cwd, "/home/user", "/home/user", ...Array.from({ length: 501 }, (_, n) => `sub${n}`), ""].join("\0")
        : `${path ? path + "\0" : ""}${p.argv.slice(5).map(cmd =>
          (cmd === "codex" && state.installed ? codexPath : cmd === "pi" ? piPath : "") + "\0").join("")}`;
      peer.write(rpc(id, exec(output, state.folderError ? 1 : 0)));
    } else if (method === "terminal.run") {
      if (state.run === "lost") peer.destroy();
      else if (state.run === "failed") peer.write(rpcError(id, "spawn_failed", "No such file or directory"));
      else if (state.run === "holder lost") peer.write(rpcError(id, "spawn_failed", "the holder did not answer"));
      else if (state.run === "unavailable" || state.run === "internal") peer.write(rpcError(id, state.run));
      else peer.write(rpc(id, { ...lead(state.address), cwd: (params as { cwd: string }).cwd,
        reason: state.run === "pending" ? "spawn_pending" : null }));
    } else if (method === "terminal.wait") {
      peer.write(rpc(id, { terminal: p.terminal, status: state.wait, ended: state.wait !== "timeout", reason: state.wait === "timeout" ? "timeout" : "status" }));
    } else if (method === "terminal.send") {
      if (state.send === "lost") peer.destroy();
      else if (state.send !== "ok") peer.write(rpcError(id, state.send));
      else peer.write(rpc(id, { turn: 1, started: true }));
    } else return;
    return true;
  } });
  const signal = AbortSignal.timeout(2500);
  const client = await connectHc({ kind: "socket", path: hc.path }, signal);
  let model = emptyWorld();
  const roster = new HcRoster("local", "Local", event => { model = reduce(model, event).model; });
  roster.start({ seq: 0, terminals: [lead("remote/t1")] }, [{ name: "remote", state: "connected" }, { name: "offline", state: "unreachable" }],
    new Map([["remote", readRooms({ spaces: [{ id: "lab", name: "Lab", folder: "/shared/lab", tabs: [] }] })]]));
  const actions = hcHire(() => ({ roster, client }), () => model);
  // Use a shorter caller limit to test that one timed-out machine does not drop the catalog.
  const offered = async () => (await actions.catalog(AbortSignal.timeout(100))).machines;
  const calls = (method: string) => hc.calls.filter(c => c.method === method).map(c => c.params);
  return { state, hc, client, roster, actions, offered, calls, signal };
}

test("catalog probes connected machines, retains responders, and browses with one bounded exec", () => fixture(async f => {
  const catalog = await f.offered();
  expect(catalog).toEqual([{ id: "hc:remote", name: "remote", workspaces: [{ id: "lab", name: "Lab" }, { id: roomOf(lead("remote/t1")).id, name: "fallback" }],
    agents: [{ kind: "codex", label: "Codex" }, { kind: "pi", label: "Pi" }] }]);
  const count = f.calls("machine.exec").length;
  const query = { machine_id: "hc:remote", path: folder.cwd };
  const result = await f.actions.directories(f.signal, catalog, query);
  expect(f.calls("machine.exec")).toHaveLength(count + 1);
  expect(f.calls("machine.exec").at(-1)).toMatchObject({ on: "remote", argv: ["sh", "-c", expect.any(String), "sh", folder.cwd] });
  expect(result).toMatchObject({ path: folder.cwd, home: "/home/user", parent: "/home/user", truncated: true });
  expect(result.directories).toHaveLength(500);
  f.state.folderError = true;
  expect(await f.actions.directories(f.signal, catalog, query)).toMatchObject({ error: "not_found" });
}));

test("hire qualifies the remote address, uses the space folder, and sends one assignment", () => fixture(async f => {
  expect(await f.actions.hire(f.signal, await f.offered(), room)).toEqual({ status: "started", machine_id: "hc:remote",
    workspace_id: "lab", pane_id: "t9", kind: "codex", message_state: "sent" });
  expect(f.calls("terminal.run")).toEqual([{ on: "remote", argv: [codexPath, "--no-daemon"], cwd: "/shared/lab",
    no_parent: true, labels: { "herdr.space": "lab" } }]);
  expect(f.calls("terminal.wait")).toEqual([{ terminal: "remote/t9", timeout: 60 }]);
  expect(f.calls("terminal.send")).toEqual([{ terminal: "remote/t9", text: room.first_message, if: "idle" }]);
}));

test("catalog and hire preserve a live lead's space label without the layout document", () => fixture(async f => {
  f.roster.missed({ seq: 1, terminals: [
    { ...lead("remote/t1"), labels: { "herdr.space": "lab", where: "Lab / Agent" } },
    { ...lead("remote/t2"), parent: "remote/t1", cwd: "/ignore", labels: { "herdr.space": "helper-only" } },
  ] }, undefined, new Map());
  const offered = await f.offered();
  expect(offered[0]?.workspaces).toEqual([{ id: "lab", name: "Lab" }]);
  expect(await f.actions.hire(f.signal, offered, room)).toMatchObject({ status: "started", workspace_id: "lab" });
  expect(f.calls("terminal.run")).toEqual([{ on: "remote", argv: [codexPath, "--no-daemon"], cwd: "/fallback",
    no_parent: true, labels: { "herdr.space": "lab" } }]);
}));

test("offers an unnamed space by folder and returns its World ID while launching with the native ID", () => fixture(async f => {
  f.roster.updateDocument("remote", readRooms({ spaces: [{ id: "lab", name: "", folder: "/shared/Garden", tabs: [] }] }));
  const offered = await f.offered();
  expect(offered[0]?.workspaces[0]).toEqual({ id: "space:lab", name: "Garden" });
  expect(await f.actions.hire(f.signal, offered, { ...room, workspace_id: "space:lab" }))
    .toMatchObject({ status: "started", workspace_id: "space:lab" });
  expect(f.calls("terminal.run")[0]).toMatchObject({ on: "remote", cwd: "/shared/Garden", labels: { "herdr.space": "lab" } });
}));

test("a done agent can receive an assignment at a lettered native address", () => fixture(async f => {
  f.state.address = "remote/t1b";
  f.state.wait = "done";
  expect(await f.actions.hire(f.signal, await f.offered(), room)).toMatchObject({ pane_id: "t1b", message_state: "sent" });
  expect(f.calls("terminal.send")).toEqual([{ terminal: "remote/t1b", text: room.first_message }]);
}));

test("a new folder uses the roster's folder id and no layout label", () => fixture(async f => {
  expect(await f.actions.hire(f.signal, await f.offered(), folder)).toMatchObject({ status: "started", kind: "pi", pane_id: "t9",
    workspace_id: roomOf({ ...lead("remote/t9"), cwd: folder.cwd }).id });
  expect(f.calls("terminal.run")).toEqual([{ on: "remote", argv: [piPath], cwd: folder.cwd, no_parent: true }]);
  expect(f.calls("terminal.wait")).toEqual([]);
}));

test.each(["blocked", "timeout"])("an unready agent (%s) stays started without a send", wait => fixture(async f => {
  f.state.wait = wait;
  expect(await f.actions.hire(f.signal, await f.offered(), room)).toMatchObject({ status: "started", message_state: "failed" });
  expect(f.calls("terminal.run")).toHaveLength(1);
  expect(f.calls("terminal.send")).toEqual([]);
}));

test.each(["pending", "lost", "failed", "unavailable", "internal", "holder lost"])("a %s run never triggers a second launch", run => fixture(async f => {
  f.state.run = run;
  expect(await f.actions.hire(f.signal, await f.offered(), room)).toMatchObject({ status: run === "failed" ? "failed" : "unknown" });
  expect(f.calls("terminal.run")).toHaveLength(1);
  expect(f.calls("terminal.wait")).toEqual([]);
}));

test("a disappeared harness fails without leaving a terminal", () => fixture(async f => {
  const offered = await f.offered();
  f.state.installed = false;
  expect(await f.actions.hire(f.signal, offered, room)).toEqual({ status: "failed" });
  expect(f.calls("terminal.run")).toEqual([]);
}));

test.each(["lost", "unavailable", "status_mismatch"])("assignment is attempted once when send reports %s", send => fixture(async f => {
  f.state.send = send;
  expect(await f.actions.hire(f.signal, await f.offered(), room)).toMatchObject({ status: "started",
    message_state: send === "status_mismatch" ? "failed" : "unknown" });
  expect(f.calls("terminal.run")).toHaveLength(1);
  expect(f.calls("terminal.send")).toHaveLength(1);
}));
