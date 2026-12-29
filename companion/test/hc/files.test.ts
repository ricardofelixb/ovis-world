import { expect, test } from "bun:test";
import { mkdtemp, mkdir, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { hcFiles } from "../../src/hc/files";
import { connectHc } from "../../src/hc/client";
import { HcRoster, type Terminal } from "../../src/hc/roster";
import { emptyWorld, reduce } from "../../src/model";
import type { Send } from "../../src/ipc/server";
import { fakeHc, rpc, type Request } from "../fake-hc";
import { until } from "../voice/fake-engine";

const key = "conv:other:t1";

test("resolve hostile-looking paths and read exact bytes only on the focused agent's machine", async () => {
  const cwd = await mkdtemp(join(tmpdir(), "ovis files '"));
  const frames: Parameters<Send>[0][] = [], chunks: Buffer[] = [];
  const owner = new AbortController();
  const text = "hi 🐑\r\nlast line";
  const image = Buffer.from([0, 0xff, 0x89, 0x50]);
  let textReply: (req: Request) => unknown = () => ({ text, first: 1, last: 2, lines: 2 });
  let release = () => {};
  const fake = await fakeHc({ onCall(req, peer) {
    if (req.method === "machine.exec") {
      const { argv, cwd } = req.params as { argv: string[]; cwd?: string };
      const run = Bun.spawnSync(argv, { cwd, stderr: "pipe" });
      peer.write(rpc(req.id, { code: run.exitCode, stdout: run.stdout.toString("base64"),
        stderr: run.stderr.toString("base64"), timed_out: false, truncated: false }));
    } else if (req.method === "file.read") {
      const response = textReply(req);
      if (response !== undefined) peer.write(rpc(req.id, response));
    }
    else return;
    return true;
  } });
  const client = await connectHc({ kind: "socket", path: fake.path }, owner.signal);
  let world = emptyWorld();
  const roster = new HcRoster("local", "Local", event => { world = reduce(world, event, { readOnly: true }).model; });
  const term: Terminal = { address: "other/t1", state: "live", created_ms: 1, pid: 1, cwd: "/not-the-foreground",
    foreground: { name: "pi", argv: ["pi"], cwd }, argv: ["pi"] };
  roster.start({ seq: 0, terminals: [term] }, [{ name: "other", state: "connected" }]);
  const scope = { client, roster };
  const reader = hcFiles(() => scope, id => world.agents[id], frame => frames.push(frame), owner.signal,
    chunk => chunks.push(chunk), () => false).request;
  const open = (stream_id: number, path: string) => reader({ type: "file.open", stream_id, agent_key: key, path });
  const read = (stream_id: number) => reader({ type: "file.read", stream_id });
  const wait = async (stream: number, type = "file.end") => {
    const found = () => frames.find(f => (f.type === type || f.type === "file.end") && f.stream_id === stream);
    await until(found, 1000);
    return found();
  };
  try {
    const name = "- $(echo wrong) ' \".txt";
    await writeFile(join(cwd, name), text);
    await writeFile(join(cwd, "sample.png"), image);
    await mkdir(join(cwd, "a"));
    await mkdir(join(cwd, "b"));
    await writeFile(join(cwd, "a", "same\".txt"), text);
    await writeFile(join(cwd, "b", "same\".txt"), text);
    await writeFile(join(cwd, "a", "only.txt"), text);
    await writeFile(join(cwd, "large.txt"), new Uint8Array(5 * 1024 * 1024));
    expect(Bun.spawnSync(["git", "init", "-q"], { cwd }).exitCode).toBe(0);
    expect(Bun.spawnSync(["git", "add", "a", "b"], { cwd }).exitCode).toBe(0);
    open(1, name);
    expect(await wait(1, "file.info")).toMatchObject({ path: join(cwd, name), kind: "text" });
    expect(fake.calls[1]?.params).toMatchObject({ on: "other", cwd, timeout: 20 });
    read(1);
    expect(await wait(1)).not.toHaveProperty("error");
    expect(fake.calls[2]).toMatchObject({ method: "file.read", params: { on: "other", path: join(cwd, name) } });
    expect(chunks[0]?.subarray(16)).toEqual(Buffer.from(text));
    open(2, "sample.png");
    expect(await wait(2, "file.info")).toMatchObject({ kind: "image", mime: "image/png" });
    read(2);
    expect(await wait(2)).not.toHaveProperty("error");
    expect(fake.calls.at(-1)).toMatchObject({ method: "machine.exec", params: { on: "other", argv: ["cat", join(cwd, "sample.png")] } });
    expect(chunks[1]?.subarray(16)).toEqual(image);
    open(3, "same\".txt");
    expect(await wait(3)).toMatchObject({ error: "ambiguous", candidates: [join(cwd, "a", "same\".txt"), join(cwd, "b", "same\".txt")] });
    open(4, "only.txt");
    expect(await wait(4, "file.info")).toMatchObject({ path: join(cwd, "a", "only.txt") });
    open(5, "missing");
    expect(await wait(5)).toMatchObject({ error: "not_found" });
    open(6, "a");
    expect(await wait(6)).toMatchObject({ error: "denied" });
    open(7, "large.txt");
    expect(await wait(7)).toMatchObject({ error: "too_large" });
    const calls = fake.calls.length;
    read(7);
    open(8, join(cwd, "a") + "/../only.txt");
    expect(await wait(8)).toMatchObject({ error: "failed" });
    expect(fake.calls).toHaveLength(calls);
    textReply = () => ({ text, first: 2, last: 3, lines: 3 });
    open(9, name);
    await wait(9, "file.info");
    read(9);
    expect(await wait(9)).toMatchObject({ error: "failed" });
    open(10, "sample.png");
    await wait(10, "file.info");
    await writeFile(join(cwd, "sample.png"), Buffer.concat([image, image]));
    read(10);
    expect(await wait(10)).toMatchObject({ error: "failed" });
    textReply = req => {
      const reply = { text, first: 1, last: 2, lines: 2 };
      release = () => { for (const peer of fake.peers) peer.write(rpc(req.id, reply)); };
      return undefined;
    };
    open(11, name);
    await wait(11, "file.info");
    read(11);
    await until(() => fake.calls.at(-1)?.method === "file.read");
    reader({ type: "file.close", stream_id: 11 });
    release();
    await Bun.sleep(20);
    expect(chunks).toHaveLength(2);
    expect(frames.some(f => f.type === "file.end" && f.stream_id === 11)).toBe(false);
    roster.updateMachines([{ name: "other", state: "disconnected" }]);
    open(12, name);
    expect(await wait(12)).toMatchObject({ error: "offline" });
  } finally { owner.abort(); await fake.close(); await rm(cwd, { recursive: true, force: true }); }
});
