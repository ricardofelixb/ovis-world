import type { DismissRequest } from "./dismiss";
import type { HireRequest } from "./hire";
import type { FileRequest } from "./files";
import type { PreviewRequest } from "../hc/preview";
import type { PullsRequest } from "./pulls";
import type { VoicesRequest } from "./voices";
import { validTerminalGrid, type TerminalAction } from "../terminal/input";
import { SPEECH_VOICES, type SpeechVoice } from "../voice/speech";
import type { ServerWebSocket } from "bun";

export type Send = (message: { type: string; [field: string]: unknown }) => void;
type Exit = "bye" | "lost" | "incompatible";

export type DeskAction = TerminalAction | { type: "speech.stop" }
  | { type: "speech.preview"; confirm_id: string; voice: SpeechVoice }
  | { type: "speech.replay"; agent_key: string; stamp: string; confirm_id: string; voice: SpeechVoice }
  | { type: "talk.begin"; agent_key: string; stamp: string; clip_id: number; voice?: SpeechVoice }
  | { type: "broadcast.begin"; clip_id: number; targets: Array<{ agent_key: string; stamp: string }> }
  | { type: "broadcast.drop"; clip_id: number; agent_key: string }
  | { type: "voice.begin"; agent_key: string; input_id: string; clip_id: number }
  | { type: "image.begin"; agent_key: string; input_id: string; clip_id: number }
  | { type: "image.cancel"; clip_id: number } | { type: "image.paste"; id: number; png: Uint8Array }
  | { type: "voice.cancel" } | { type: "voice.clip"; id: number; wav: Uint8Array };

const pngMagic = Buffer.from("89504e470d0a1a0a", "hex");
const MAX_VOICE_CLIP_BYTES = 60 + 300 * 32000;
const clipId = (id: number) => Number.isInteger(id) && id >= 0 && id <= 0xffffffff;

type Routes = {
  snapshot(): void;
  focus?(agentKey: string | null): void;
  seen?(agentKey: string, finish: unknown): void;
  action?(msg: DeskAction): void;
  hire?(msg: HireRequest): void;
  dismiss?(msg: DismissRequest): void;
  preview?(msg: PreviewRequest): void;
  pulls?(msg: PullsRequest): void;
  voices?(msg: VoicesRequest): void;
  files?(msg: FileRequest): void;
};

export function startIpc(open: (send: Send, signal: AbortSignal, blocked: () => boolean, binary: (packet: Buffer) => void) => Routes) {
  let focused: string | null = null;
  const token = crypto.getRandomValues(new Uint8Array(32)).toHex();
  const owner = new AbortController();
  const done = Promise.withResolvers<Exit>();
  const pressure = { queued: 0, dropped: 0 };
  let game: ServerWebSocket<unknown> | undefined;
  let routes: Routes | undefined;
  let lastBeat = 0;
  let claimed = false;
  // The first start on a PC compiles shaders for several seconds before the game says hello.
  let deadline = setTimeout(() => finish("lost"), 15_000);
  const clock = setInterval(() => {
    if (!game) return;
    if (performance.now() - lastBeat > 4000) game.terminate();
    else send({ type: "heartbeat" });
  }, 1000);

  function finish(reason: Exit) {
    clearInterval(clock);
    clearTimeout(deadline);
    owner.abort();
    void server.stop(true);
    done.resolve(reason);
  }

  function send(message: Parameters<Send>[0]) {
    write(JSON.stringify({ v: 1, ...message }));
  }

  function write(frame: string | Buffer) {
    if (!game) return;
    const sent = game.send(frame);
    if (sent === -1) pressure.queued++;
    if (sent === 0) {
      pressure.dropped++;
      game.terminate(); // Never continue a patch stream with a hole.
    }
  }

  const server = Bun.serve({
    hostname: "127.0.0.1", port: 0,
    fetch(request, server) {
      if (server.requestIP(request)?.address === "127.0.0.1" && server.upgrade(request)) return;
      return new Response(null, { status: 403 });
    },
    websocket: {
      backpressureLimit: 8 * 1024 * 1024, maxPayloadLength: 16 * 1024 * 1024 + 65536,
      message(ws, raw) {
        if (ws.readyState !== WebSocket.OPEN) return;
        if (typeof raw !== "string") {
          if (ws !== game || !routes || raw.length < 24 || raw.readUInt32LE(0) !== 1 || raw.readUInt32LE(8) !== 0) return ws.close(1003);
          if (raw.readUInt32LE(12) === 4) {
            if (raw.length > 16 * 1024 * 1024 + 16 || !raw.subarray(16, 24).equals(pngMagic)) return ws.close(1003);
            return routes.action?.({ type: "image.paste", id: raw.readUInt32LE(4), png: raw.subarray(16) });
          }
          if (raw.length < 62 || raw.length > MAX_VOICE_CLIP_BYTES || raw.length % 2 || raw.readUInt32LE(12) !== 1 ||
            raw.toString("ascii", 16, 20) !== "RIFF" || raw.readUInt32LE(20) !== raw.length - 24 ||
            raw.toString("ascii", 24, 32) !== "WAVEfmt " || raw.readUInt32LE(40) !== 16000 ||
            raw.readUInt16LE(38) !== 1 || raw.readUInt16LE(50) !== 16 || raw.readUInt32LE(56) !== raw.length - 60) return ws.close(1003);
          routes.action?.({ type: "voice.clip", id: raw.readUInt32LE(4), wav: raw.subarray(16) });
          return;
        }
        let msg;
        try { msg = JSON.parse(raw); } catch { return ws.close(1007); }
        if (ws !== game) {
          if (claimed || msg?.type !== "hello" || msg.token !== token || msg.protocol !== "ovis-world-ipc" ||
              !Number.isInteger(msg.minor) || msg.minor < 0 || typeof msg.game_version !== "string") return ws.close(1008);
          claimed = true;
          game = ws;
          if (msg.major !== 1 || msg.v !== 1) {
            ws.send(JSON.stringify({ v: 1, type: "incompatible", need: 1 }));
            return ws.close(1000);
          }
          clearTimeout(deadline);
          lastBeat = performance.now();
          send({ type: "welcome", protocol: "ovis-world-ipc", major: 1, minor: 0 });
          routes = open(send, owner.signal, () => ws.getBufferedAmount() > 0, write);
          return;
        }
        if (!routes || msg?.v !== 1) return ws.close(1008);
        switch (msg.type) {
          case "heartbeat":
            lastBeat = performance.now();
            if (typeof msg.id === "string") send({ type: "heartbeat", id: msg.id });
            break;
          case "world.resync": routes.snapshot(); break;
          case "hire.options": case "hire.directories": case "hire.create": case "hire.create_workspace": routes.hire?.(msg); break;
          case "desk.preview.read": routes.preview?.(msg); break;
          case "agent.dismiss": routes.dismiss?.(msg); break;
          case "prs.watch": case "prs.open": case "prs.close": routes.pulls?.(msg); break;
          case "file.open": case "file.read": case "file.close":
            if (clipId(msg.stream_id) && (msg.type !== "file.open" || (focused && focused === msg.agent_key))) routes.files?.(msg);
            break;
          case "talk.begin":
            if (!focused && clipId(msg.clip_id) && typeof msg.agent_key === "string" && typeof msg.stamp === "string" &&
              /^[a-f0-9]{64}$/.test(msg.stamp) && (msg.voice === undefined || SPEECH_VOICES.includes(msg.voice))) routes.action?.(msg);
            break;
          case "broadcast.begin": {
            if (focused || Object.keys(msg).length !== 4 || !clipId(msg.clip_id) ||
              !Array.isArray(msg.targets) || msg.targets.length < 1 || msg.targets.length > 12) break;
            const seenKeys = new Set<string>();
            const ok = msg.targets.every((t: unknown) => {
              if (!t || typeof t !== "object" || Array.isArray(t) || Object.keys(t).length !== 2) return false;
              const entry = t as Record<string, unknown>;
              if (typeof entry.agent_key !== "string" || !entry.agent_key || seenKeys.has(entry.agent_key) ||
                typeof entry.stamp !== "string" || !/^[a-f0-9]{64}$/.test(entry.stamp)) return false;
              seenKeys.add(entry.agent_key);
              return true;
            });
            if (ok) routes.action?.(msg);
            break;
          }
          case "broadcast.drop":
            if (!focused && Object.keys(msg).length === 4 && clipId(msg.clip_id) &&
              typeof msg.agent_key === "string" && msg.agent_key.length > 0) routes.action?.(msg);
            break;
          case "voice.cancel": routes.action?.(msg); break;
          case "image.cancel": if (clipId(msg.clip_id)) routes.action?.(msg); break;
          case "voices.install": case "voices.cancel": case "voices.remove":
            if (Object.keys(msg).length === 2) routes.voices?.(msg);
            break;
          case "speech.stop":
            if (Object.keys(msg).length === 2) routes.action?.(msg);
            break;
          case "speech.preview":
            if (SPEECH_VOICES.includes(msg.voice) && typeof msg.confirm_id === "string" && /^[\w.:-]{1,128}$/.test(msg.confirm_id)) routes.action?.(msg);
            break;
          case "speech.replay":
            if (!focused && typeof msg.agent_key === "string" && msg.agent_key &&
              typeof msg.stamp === "string" && /^[a-f0-9]{64}$/.test(msg.stamp) &&
              typeof msg.confirm_id === "string" && /^[\w.:-]{1,128}$/.test(msg.confirm_id) &&
              SPEECH_VOICES.includes(msg.voice)) routes.action?.(msg);
            break;
          case "terminal.begin": case "terminal.end": case "terminal.scroll":
          case "terminal.resize": case "terminal.key": case "terminal.wheel": case "voice.begin": case "image.begin":
            if (!focused || focused !== msg.agent_key) break;
            if (msg.type === "terminal.scroll" && !Number.isSafeInteger(msg.lines)) break;
            if ((msg.type === "terminal.resize" ||
              (msg.type === "terminal.begin" && (msg.cols !== undefined || msg.rows !== undefined))) &&
              !validTerminalGrid(msg.cols, msg.rows)) break;
            const begin = msg.type === "voice.begin" || msg.type === "image.begin";
            if ((msg.type === "terminal.key" || msg.type === "terminal.wheel" || begin) &&
              (typeof msg.input_id !== "string" || !msg.input_id)) break;
            if (msg.type === "terminal.key" && (typeof msg.key !== "string" || typeof msg.text !== "string" ||
              ![msg.shift, msg.ctrl, msg.alt].every(value => typeof value === "boolean"))) break;
            if (msg.type === "terminal.wheel" && (!Number.isSafeInteger(msg.delta) || msg.delta === 0 ||
              msg.delta < -20 || msg.delta > 20 || !Number.isSafeInteger(msg.col) || msg.col < 0 || msg.col > 0xffffffff ||
              !Number.isSafeInteger(msg.row) || msg.row < 0 || msg.row > 0xffffffff ||
              ![msg.shift, msg.ctrl, msg.alt].every(value => typeof value === "boolean"))) break;
            if (begin && !clipId(msg.clip_id)) break;
            routes.action?.(msg);
            break;
          case "focus.set":
            if (msg.agent_key === null || typeof msg.agent_key === "string") {
              focused = msg.agent_key;
              routes.focus?.(focused);
            }
            break;
          case "seen.share":
            if (typeof msg.agent_key === "string" && msg.agent_key && (!focused || msg.agent_key === focused))
              routes.seen?.(msg.agent_key, msg.finish);
            break;
          case "bye": finish("bye"); break;
        }
      },
      close(ws) {
        if (game !== ws || owner.signal.aborted) return;
        game = undefined;
        if (!routes) return finish("incompatible");
        owner.abort();
        deadline = setTimeout(() => finish("lost"), 5000);
      },
    },
  });
  return { hostname: server.hostname, port: server.port!, token, closed: done.promise, pressure };
}
