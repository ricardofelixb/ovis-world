import type { ServerWebSocket } from "bun";
import type { ClientMessage, MachineRoster, ServerFeature, ServerMessage } from "../../src/ovis/protocol";
import { loadScenario, type Scenario, snapshot } from "./scenario";

import { Terminal } from "./terminal";

interface Connection {
  id: string;
  terminal?: Terminal;
  machines?: "notify" | "full";
}
type Socket = ServerWebSocket<Connection>;

export async function startFakeOvis(input: string | Scenario, options: { requireToken?: boolean } = {}) {
  const scenario = typeof input === "string" ? await loadScenario(input) : input;
  const token = options.requireToken ? crypto.randomUUID() : undefined;
  const log = { requests: [] as string[], frames: [] as ClientMessage[], sent: [] as ServerMessage[] };
  const sockets = new Set<Socket>();
  const features: ServerFeature[] = ["submit", "input-ready", "agent-only", "session-target", "prompt-watch",
    "conversation-watch", "conversation-watch-detached", "machine-events", "machine-events-notify", "ping"];
  if (scenario.runtime === "pty-cli") features.push("watch");
  let roster = snapshot([], 0);
  let now = 0, cursor = 0, connection = 0;
  function machines(): MachineRoster {
    return { machines: [{ id: "local", name: "Observatory", kind: "local", state: "connected", enabled: true, error: null, snapshot: roster }] };
  }
  function send(ws: Socket, frame: ServerMessage) {
    log.sent.push(structuredClone(frame));
    ws.send(JSON.stringify(frame));
  }
  // Ovis a422cfa0d, apps/host/core/connections.ts
  function notify(ws: Socket) {
    if (ws.data.machines === "notify") send(ws, { type: "machines-changed", revision: cursor });
    if (ws.data.machines === "full") send(ws, { type: "machine-event", event: { type: "machines", ...machines() } });
  }
  function emit(frame: ServerMessage) {
    if (frame.type === "pane-status") {
      const pane = roster.panes.find(p => p.pane_id === frame.pane_id);
      if (pane) Object.assign(pane, { agent_status: frame.agent_status, finish_id: frame.finish_id });
    }
    for (const ws of sockets) {
      if (frame.type === "pty-data") ws.data.terminal?.output(frame.pane_id, frame.data);
      else send(ws, frame);
    }
  }
  function advance(ms: number) {
    if (!Number.isSafeInteger(ms) || ms < 0) throw new Error("Invalid time advance");
    const end = now + ms;
    while (cursor < scenario.steps.length) {
      const step = scenario.steps[cursor]!;
      if (!Number.isSafeInteger(step.at_ms) || step.at_ms < now) throw new Error("Invalid timeline order");
      if (step.at_ms > end) break;
      now = step.at_ms;
      cursor++;
      if ("roster" in step) {
        roster = snapshot(step.roster, cursor);
        emit({ type: "session-changed" });
        for (const ws of sockets) notify(ws);
      } else if ("emit" in step) emit(step.emit);
      else if ("drop" in step) {
        for (const ws of sockets) ws.close(1012, "restart");
        sockets.clear();
      } else if ("expect" in step && !log.requests.includes(step.expect)) {
        throw new Error(`Expected ${step.expect} by ${now}ms`);
      }
    }
    now = end;
  }
  advance(0);
  const server = Bun.serve({
    hostname: "127.0.0.1", port: 0,
    fetch(req, server) {
      const url = new URL(req.url);
      const route = `${req.method} ${url.pathname}`;
      log.requests.push(route + url.search);
      if (token && ![ `Bearer ${token}`, `Device ${token}` ].includes(req.headers.get("authorization") ?? "")) {
        return Response.json({ error: { code: "token_required" } }, { status: 401 });
      }
      switch (route) {
        // Ovis a422cfa0d, apps/host/routes/machine-api.ts
        case "GET /api/machines": return Response.json(machines());
        // Ovis a422cfa0d, apps/host/routes/local-routes.ts
        case "GET /api/session":
        case "GET /api/session/passive": return Response.json({ snapshot: roster });
        // Ovis a422cfa0d, apps/host/core/socket.ts
        case "GET /ws":
          if (server.upgrade(req, { data: { id: String(++connection) } })) return;
          return new Response(null, { status: 400 });
        default: return new Response(null, { status: 404 });
      }
    },
    websocket: {
      data: {} as Connection,
      open(ws) {
        ws.data.terminal = new Terminal(frame => send(ws, frame), () => ws.close(4008, "slow consumer"));
        sockets.add(ws);
        send(ws, { type: "features", features, connection: ws.data.id });
        send(ws, { type: "snapshot", snapshot: roster, features, connection: ws.data.id });
      },
      message(ws, raw) {
        const frame: ClientMessage = JSON.parse(raw.toString());
        log.frames.push(frame);
        switch (frame.type) {
          case "machine-events":
            ws.data.machines = frame.enabled ? frame.notify ? "notify" : "full" : undefined;
            notify(ws);
            break;
          case "ping": send(ws, { type: "pong", id: frame.id }); break;
          default: ws.data.terminal?.receive(frame);
        }
      },
      close(ws) { sockets.delete(ws); },
    },
  });
  return { url: server.url.origin, token, log, advance, close: () => server.stop(true) };
}
