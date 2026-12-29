import { expect, test } from "bun:test";
import { connectHc } from "../../src/hc/client";
import { core, fakeHc, frame, hello, rpc } from "../fake-hc";

const socket = (path: string) => ({ kind: "socket", path } as const);
const signal = () => AbortSignal.timeout(1500);

test("negotiates a split hello and registers streams before coalesced frames", async () => {
  const received: string[] = [];
  const done = Promise.withResolvers<void>();
  const server = await fakeHc({
    onHello({ id }, peer) {
      const reply = hello(id);
      peer.write(reply.subarray(0, 9));
      setTimeout(() => peer.write(reply.subarray(9)), 10);
    },
    onCall({ id, method }, peer) {
      if (method !== "events.subscribe") return;
      const output = Buffer.concat([rpc(id, { channel: 1, seq: 2, terminals: [] }), frame(1, 3, "size"),
        frame(1, 0, "abcd"), frame(1, 0, "ef"), frame(1, 2, '{"reason":"exited"}')]);
      peer.write(output.subarray(0, 5));
      setTimeout(() => peer.write(output.subarray(5)), 10);
      return true;
    },
  });
  try {
    const client = await connectHc(socket(server.path), signal());
    expect(client.core).toEqual(core);
    expect(server.calls[0]).toMatchObject({ jsonrpc: "2.0", method: "hello", params: { generation: 1, framed: true } });
    expect(await client.stream("events.subscribe", {}, {
      data(bytes) { received.push(bytes.toString()); },
      control: (kind, bytes) => received.push(`${kind}:${bytes}`),
      close: bytes => { received.push(bytes.toString()); done.resolve(); },
    })).toMatchObject({ seq: 2 });
    await done.promise;
    expect(received).toEqual(["3:size", "abcd", "ef", '{"reason":"exited"}']);
    // An RPC round trip also lets the server consume earlier writes.
    await client.call("machine.list", {});
    expect(server.controls.map(f => [f.channel, f.kind, f.payload.readUInt32LE()])).toEqual([[1, 1, 4], [1, 1, 2]]);
    client.close();
  } finally { await server.close(); }
});

test("matches out-of-order calls, exposes error kinds, and never replays aborted calls", async () => {
  let first = 0;
  const server = await fakeHc({ onCall({ method, id }, peer) {
    if (method === "first") { first = id; return true; }
    if (method === "second") {
      peer.write(Buffer.concat([rpc(id, "second"), rpc(first, "first")]));
      return true;
    }
    if (method === "problem") {
      peer.write(frame(0, 0, JSON.stringify({ jsonrpc: "2.0", id,
        error: { code: -32000, message: "not here", data: { kind: "not_found" } } })));
      return true;
    }
    if (method === "hang") return true;
  } });
  try {
    const client = await connectHc(socket(server.path), signal());
    expect(await Promise.all([client.call("first", {}), client.call("second", {})])).toEqual(["first", "second"]);
    await expect(client.call("problem", {})).rejects.toMatchObject({ kind: "not_found" });
    const abort = new AbortController();
    const hanging = client.call("hang", {}, abort.signal);
    abort.abort();
    await expect(hanging).rejects.toMatchObject({ name: "AbortError" });
    expect(await client.call("machine.list", {})).toEqual({ machines: [] });
    expect(server.calls.filter(call => call.method === "hang")).toHaveLength(1);
    client.close();
  } finally { await server.close(); }
});

test("closes as soon as an oversized frame header arrives and rejects pending calls", async () => {
  const server = await fakeHc({ onCall(_request, peer) {
    const header = Buffer.alloc(9);
    header.writeUInt32LE(16 * 1024 * 1024 + 1, 5);
    peer.write(header);
    return true;
  } });
  try {
    const client = await connectHc(socket(server.path), signal());
    await expect(client.call("in-flight", {})).rejects.toThrow("Frame too large");
    await client.closed;
  } finally { await server.close(); }
});
