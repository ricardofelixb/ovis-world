import { spawn } from "node:child_process";
import { createConnection } from "node:net";

export type HcTarget = { kind: "socket"; path: string } | { kind: "ssh"; host: string; args: string[] };
const MAX_PAYLOAD = 16 * 1024 * 1024;
const HEADER = 9;
const DATA = 0, CREDIT = 1, CLOSE = 2;
export const RESIZE = 3;
export type HcChannel = { data(text: string): boolean; resize(cols: number, rows: number): void; close(): void };

type Handlers = {
  data(bytes: Buffer): number | void;
  close?(bytes: Buffer): void;
  disconnect?(): void;
  control?(kind: number, bytes: Buffer): void;
};
type Reply = { id: number; result?: unknown; error?: { message?: string; data?: { kind?: string } } };
type Hello = { generation: number; framed: boolean; core: { id: string; name: string } };
type Pending = { receive(reply: Reply): void; reject(error: unknown): void };

function frame(channel: number, kind: number, bytes: Buffer) {
  if (bytes.length > MAX_PAYLOAD) throw new Error("Frame too large");
  const header = Buffer.alloc(HEADER);
  header.writeUInt32LE(channel);
  header[4] = kind;
  header.writeUInt32LE(bytes.length, 5);
  return Buffer.concat([header, bytes]);
}

export async function connectHc(target: HcTarget, signal: AbortSignal) {
  signal.throwIfAborted();
  const child = target.kind === "ssh" ? spawn("ssh", target.args, { stdio: ["pipe", "pipe", "ignore"], windowsHide: true }) : null;
  const socket = target.kind === "socket" ? createConnection(target.path) : null;
  const input = child?.stdout ?? socket!;
  const output = child?.stdin ?? socket!;
  const { promise: closed, resolve: end } = Promise.withResolvers<void>();
  const requests = new Map<number, Pending>();
  const streams = new Map<number, Handlers>();
  let failure: Error | undefined;
  let id = 0;
  let plain = true;
  let line = Buffer.alloc(0);
  const header = Buffer.alloc(HEADER);
  let headerUsed = 0, used = 0;
  let payload: Buffer | undefined;

  function close(error = new Error("hc disconnected")) {
    if (failure) return;
    failure = error;
    signal.removeEventListener("abort", abort);
    for (const call of requests.values()) call.reject(error);
    for (const handlers of streams.values()) handlers.disconnect?.();
    streams.clear();
    input.destroy();
    if (output !== input) output.destroy();
    child?.kill();
    end();
  }
  function abort() { close(); }
  function reply(bytes: Buffer) {
    const message: Reply = JSON.parse(bytes.toString());
    requests.get(message.id)?.receive(message);
  }
  function dispatch(channel: number, kind: number, bytes: Buffer) {
    if (channel === 0) {
      if (kind === DATA) reply(bytes);
      return;
    }
    const handlers = streams.get(channel);
    if (!handlers) return;
    if (kind === DATA) {
      const consumed = handlers.data(bytes) ?? bytes.length;
      if (failure || !consumed || streams.get(channel) !== handlers) return;
      const credit = Buffer.alloc(4);
      credit.writeUInt32LE(consumed);
      output.write(frame(channel, CREDIT, credit));
    } else if (kind === CLOSE) {
      streams.delete(channel);
      handlers.close?.(bytes);
    } else if (kind !== CREDIT) handlers.control?.(kind, bytes);
  }
  function read(chunk: Buffer) {
    if (plain) {
      const newline = chunk.indexOf(10);
      const part = newline < 0 ? chunk : chunk.subarray(0, newline);
      if (line.length + part.length > MAX_PAYLOAD) throw new Error("Frame too large");
      line = Buffer.concat([line, part]);
      if (newline < 0) return;
      plain = false;
      reply(line);
      line = Buffer.alloc(0);
      chunk = chunk.subarray(newline + 1);
    }
    let at = 0;
    while (at < chunk.length && !failure) {
      if (!payload) {
        const copied = chunk.copy(header, headerUsed, at, at + HEADER - headerUsed);
        headerUsed += copied;
        at += copied;
        if (headerUsed < HEADER) return;
        const size = header.readUInt32LE(5);
        if (size > MAX_PAYLOAD) throw new Error("Frame too large");
        payload = Buffer.allocUnsafe(size);
      }
      const copied = chunk.copy(payload, used, at, at + payload.length - used);
      at += copied;
      used += copied;
      if (used !== payload.length) return;
      dispatch(header.readUInt32LE(), header[4]!, payload);
      payload = undefined;
      used = headerUsed = 0;
    }
  }
  const disconnected = () => close();
  input.on("data", (chunk: Buffer) => {
    try { read(chunk); } catch (error) { close(error instanceof SyntaxError ? new Error("Invalid hc JSON") : error as Error); }
  });
  input.on("error", disconnected).once("end", disconnected).once("close", disconnected);
  if (output !== input) output.on("error", disconnected);
  child?.on("error", disconnected).once("exit", disconnected);
  signal.addEventListener("abort", abort, { once: true });

  function request<T>(method: string, params: object, owner?: AbortSignal, register?: (result: T) => void): Promise<T> {
    return new Promise((resolve, reject) => {
      if (failure) return reject(failure);
      if (owner?.aborted) return reject(owner.reason);
      const next = ++id;
      function clear() { requests.delete(next); owner?.removeEventListener("abort", cancel); }
      function fail(error: unknown) { clear(); reject(error); }
      function cancel() { fail(owner?.reason); }
      requests.set(next, { reject: fail, receive(message) {
        if (message.error) return fail(Object.assign(new Error("hc rejected the request"), {
          kind: message.error.data?.kind, rpcMessage: message.error.message,
        }));
        const result = message.result as T;
        try { register?.(result); } catch (error) { return fail(error); }
        clear();
        resolve(result);
      } });
      owner?.addEventListener("abort", cancel, { once: true });
      try {
        const bytes = JSON.stringify({ jsonrpc: "2.0", id: next, method, params });
        output.write(plain ? bytes + "\n" : frame(0, DATA, Buffer.from(bytes)));
      } catch (error) { fail(error); }
    });
  }

  try {
    const hello = await request<Hello>("hello", { generation: 1, framed: true, resize_notifications: true }, AbortSignal.timeout(5000));
    if (hello?.framed !== true || hello.generation !== 1 || typeof hello.core?.id !== "string" || typeof hello.core.name !== "string") {
      throw new Error("Invalid hc hello");
    }
    return {
      core: hello.core, call: request, closed, close: () => close(),
      stream<T extends { channel: number }>(method: string, params: object, handlers: Handlers,
        opened?: (result: T, stream: HcChannel) => void) {
        // Keep a pending attach registered until the core replies, even if the seat ends.
        // Its late channel needs a CLOSE before the first frame can be dispatched.
        return request<T>(method, params, opened ? undefined : AbortSignal.timeout(5000), result => {
          const channel = result?.channel;
          if (!Number.isInteger(channel) || channel <= 0 || channel > 0xffffffff || streams.has(channel)) {
            throw new Error("Invalid hc stream channel");
          }
          streams.set(channel, handlers);
          const send = (kind: number, bytes: Buffer) => {
            if (failure || streams.get(channel) !== handlers) return false;
            output.write(frame(channel, kind, bytes));
            return true;
          };
          opened?.(result, {
            data: text => send(DATA, Buffer.from(text)),
            resize(cols, rows) {
              const bytes = Buffer.alloc(4);
              bytes.writeUInt16LE(cols);
              bytes.writeUInt16LE(rows, 2);
              send(RESIZE, bytes);
            },
            close() {
              if (send(CLOSE, Buffer.alloc(0))) streams.delete(channel);
            },
          });
        });
      },
    };
  } catch (error) { close(); throw error; }
}