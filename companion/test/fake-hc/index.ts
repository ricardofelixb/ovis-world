import { createServer, type Socket } from "node:net";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { randomUUID } from "node:crypto";

export type Request = { id: number; method: string; params: unknown };
export type Frame = { channel: number; kind: number; payload: Buffer };
export const core = { id: "scratch-core", name: "Scratch" };
export const result = (id: number, value: unknown) => ({ jsonrpc: "2.0", id, result: value });
export const line = (value: unknown) => Buffer.from(JSON.stringify(value) + "\n");
export function frame(channel: number, kind: number, payload: Uint8Array | string) {
  const bytes = Buffer.from(payload);
  const header = Buffer.alloc(9);
  header.writeUInt32LE(channel, 0);
  header[4] = kind;
  header.writeUInt32LE(bytes.length, 5);
  return Buffer.concat([header, bytes]);
}
export const rpc = (id: number, value: unknown) => frame(0, 0, JSON.stringify(result(id, value)));
export const rpcError = (id: number, kind: string, message = "Rejected by hc") => frame(0, 0,
  JSON.stringify({ jsonrpc: "2.0", id, error: { code: -32000, message, data: { kind } } }));
export const hello = (id: number) => line(result(id, { generation: 1, framed: true, core }));

export async function fakeHc(options: {
  path?: string;
  terminals?: unknown[];
  machines?: unknown[];
  seq?: number;
  paint?: string;
  onHello?: (request: Request, peer: Socket) => void;
  onCall?: (request: Request, peer: Socket) => boolean | void;
  onControl?: (control: Frame, peer: Socket) => void;
} = {}) {
  const dir = mkdtempSync(join(tmpdir(), "whc-"));
  const path = options.path ?? (process.platform === "win32" ? `\\\\.\\pipe\\world-hc-${randomUUID()}` : join(dir, "hc.sock"));
  const calls: Request[] = [];
  const controls: Frame[] = [];
  const peers = new Set<Socket>();
  const server = createServer(peer => {
    peers.add(peer);
    peer.on("error", () => {});
    peer.on("close", () => peers.delete(peer));
    let plain = true;
    let nextChannel = 1;
    let buffer = Buffer.alloc(0);
    peer.on("data", (chunk: Buffer) => {
      buffer = Buffer.concat([buffer, chunk]);
      if (plain) {
        const end = buffer.indexOf(10);
        if (end === -1) return;
        const request: Request = JSON.parse(buffer.subarray(0, end).toString());
        buffer = buffer.subarray(end + 1);
        plain = false;
        calls.push(request);
        if (options.onHello) options.onHello(request, peer);
        else peer.write(hello(request.id));
      }
      while (buffer.length >= 9) {
        const size = buffer.readUInt32LE(5);
        if (buffer.length < size + 9) return;
        const channel = buffer.readUInt32LE(0), kind = buffer[4]!;
        const payload = buffer.subarray(9, size + 9);
        buffer = buffer.subarray(size + 9);
        if (channel !== 0 || kind !== 0) {
          const control = { channel, kind, payload };
          controls.push(control);
          options.onControl?.(control, peer);
          continue;
        }
        const request: Request = JSON.parse(payload.toString());
        calls.push(request);
        if (options.onCall?.(request, peer)) continue;
        if (request.method === "events.subscribe") peer.write(rpc(request.id, {
          seq: options.seq ?? 0, terminals: options.terminals ?? [], channel: 1,
        }));
        else if (request.method === "machine.list") peer.write(rpc(request.id, { machines: options.machines ?? [] }));
        else if (request.method === "terminal.attach") {
          const { terminal: address, cols, rows } = request.params as { terminal: string; cols: number; rows: number };
          const terminal = (options.terminals as { address: string }[] | undefined)?.find(t => t.address === address);
          const channel = ++nextChannel;
          const size = Buffer.alloc(4);
          size.writeUInt16LE(cols, 0);
          size.writeUInt16LE(rows, 2);
          peer.write(Buffer.concat([rpc(request.id, { channel, terminal, resize_notifications: true }),
            frame(channel, 3, size), frame(channel, 0, options.paint ?? "Ready") ]));
        }
        else if (request.method === "terminal.read") peer.write(rpc(request.id, { text: options.paint ?? "Ready", complete: true, how: "screen" }));
        else if (request.method === "doc.get") peer.write(rpc(request.id, { value: null, version: 0 }));
        else if (request.method === "machine.exec" &&
          (request.params as { argv?: string[] }).argv?.slice(0, 3).join(" ") === "gh pr list") {
          // Unconfigured QA rooms have an empty pull board. Never run a process here.
          peer.write(rpc(request.id, { code: 0, stdout: "W10=", stderr: "", timed_out: false, truncated: false }));
        }
        else throw new Error(`Unexpected fake hc method: ${request.method}`);
      }
    });
  });
  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(path, resolve);
  });
  return {
    path, calls, controls, peers,
    notify(value: unknown) { for (const peer of peers) peer.write(frame(1, 0, line(value))); },
    async close() {
      for (const peer of peers) peer.destroy();
      await new Promise<void>(resolve => server.close(() => resolve()));
      rmSync(dir, { recursive: true, force: true });
    },
  };
}