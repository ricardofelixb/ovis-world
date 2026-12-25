import type { ServerWebSocket } from "bun";
import { sessionBinding, type ClientMessage, type MachineRoster, type PanePromptResponse, type ServerFeature, type ServerMessage } from "../../src/ovis/protocol";
import { loadScenario, type Scenario, snapshot } from "./scenario";
import { Terminal } from "./terminal";
import { transcription } from "./voice";

interface Connection {
  id: string;
  machineId?: string;
  terminal?: Terminal;
  watches: Set<string>;
  machines?: "notify" | "full";
}
type Socket = ServerWebSocket<Connection>;

export async function startFakeOvis(input: string | Scenario, options: {
  visible?: () => string;
  conversation?: () => unknown;
  targets?: (paneId: string) => string | undefined;
  refusals?: Record<string, { code: string; message: string }>;
  beforeSubmitReceipt?: () => Promise<void>;
  terminalInsert?: boolean;
  paneImage?: (machine: string, request: Request) => Response | Promise<Response>;
  detachedWatch?: boolean; requireToken?: boolean; finishes?: unknown[]; manualRole?: boolean; manualReady?: boolean; manualReceipt?: boolean;
  replay?: ConstructorParameters<typeof Terminal>[4];
  silentAttach?: boolean; manualGeometry?: boolean; geometry?: { cols: number; rows: number; fixed?: boolean };
  trace?: (socket: string, frame: ClientMessage | ServerMessage) => void;
  transcript?: string; transcribe?: (request: Request) => Response | Promise<Response>; offline?: () => boolean;
  role?: () => "drive" | "watch"; machines?: () => MachineRoster;
  agents?: (machine: string) => unknown[];
  createTab?: (machine: string, request: Request) => Response | Promise<Response>;
  createWorkspace?: (machine: string, request: Request) => Response | Promise<Response>;
  directories?: (machine: string, path: string, request: Request) => Response | Promise<Response>;
  closePane?: (machine: string, request: Request) => Response | Promise<Response>;
  file?: (machine: string, route: "stat" | "file", request: Request) => Response | Promise<Response>;
  usage?: (request: Request) => Response | Promise<Response>;
  pullRequests?: (machine: string, request: Request) => Response | Promise<Response>;
  pullRequest?: (machine: string, request: Request) => Response | Promise<Response>;
  github?: (route: string, request: Request) => Response | Promise<Response>;
} = {}) {
  const scenario = typeof input === "string" ? await loadScenario(input) : input;
  const token = options.requireToken ? crypto.randomUUID() : undefined;
  const log = { seen: [] as unknown[], requests: [] as string[], frames: [] as ClientMessage[], sent: [] as ServerMessage[] };
  const sockets = new Set<Socket>();
  const prompts = new Map<string, PanePromptResponse>();
  const features = (["submit", "input-ready", "agent-only", "session-target", "prompt-watch",
    "conversation-watch", "conversation-watch-detached", "machine-events", "machine-events-notify", "ping"] as ServerFeature[])
    .filter(f => options.detachedWatch !== false || f !== "conversation-watch-detached");
  features.push("input-receipt", "keys-receipt");
  if (options.terminalInsert !== false) features.push("terminal-insert");
  if (scenario.runtime === "pty-cli") features.push("watch");
  else features.push("terminal-history", "terminal-modes");
  let roster = snapshot([], 0);
  let sendError: string | undefined;
  let dropSubmit = false;
  function binding(paneId: string) {
    const pane = roster.panes.find(p => p.pane_id === paneId);
    if (pane?.agent && ["agy", "claude", "pi"].includes(pane.agent)) return options.targets?.(paneId) ?? null;
    return pane && sessionBinding(pane, roster.herdr_lifetime);
  }
  let now = 0, cursor = 0, connection = 0;
  function machines(): MachineRoster {
    if (options.machines) return options.machines();
    return { machines: [{ id: "local", name: "Observatory", kind: "local", state: "connected", enabled: true, error: null, snapshot: roster }] };
  }
  function send(ws: Socket, frame: ServerMessage) {
    options.trace?.(ws.data.id, frame);
    log.sent.push(structuredClone(frame));
    ws.send(JSON.stringify(frame));
  }
  // Ovis host connections: notify vs full machine events.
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
      if (frame.type === "prompt-changed" && !ws.data.watches.has(`prompt-watch:${frame.pane_id}`)) continue;
      if ((frame.type === "conversation-changed" || frame.type === "conversation-delta") && !ws.data.watches.has(`conversation-watch:${frame.pane_id}`)) continue;
      if (frame.type === "pty-data" && !frame.flow && frame.zstd === undefined) ws.data.terminal?.output(frame.pane_id, frame.data, frame.replay, frame.paint);
      else send(ws, frame);
    }
  }
  // Prompt watches end when a pane closes; a replacement pane cannot inherit a watch.
  function replaceRoster(next: typeof roster) {
    const previous = roster;
    roster = next;
    emit({ type: "session-changed" });
    for (const { pane_id } of previous.panes) {
      if (next.panes.some(p => p.pane_id === pane_id)) continue;
      prompts.delete(pane_id);
      for (const ws of sockets) {
        ws.data.terminal?.detach(pane_id);
        ws.data.watches.delete(`conversation-watch:${pane_id}`);
        if (ws.data.watches.delete(`prompt-watch:${pane_id}`)) {
          send(ws, { type: "error", pane_id, code: "prompt_watch_ended", message: "Pane closed" });
        }
      }
    }
    for (const ws of sockets) notify(ws);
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
        replaceRoster(snapshot(step.roster, cursor, roster));
      } else if ("send_error" in step) {
        sendError = step.send_error;
      } else if ("prompt" in step) {
        const { pane, question } = step.prompt;
        const id = `card-${cursor}`;
        prompts.set(pane, { prompt: question === null ? null : {
          id, question, kind: "question", agent: "codex", title: "Sky chart", body: null,
          options: [{ label: "Orion", description: null }], multi_select: false, custom_option_index: null,
        } });
        emit({ type: "prompt-changed", pane_id: pane, signature: id });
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
      if (options.offline?.()) return new Response(null, { status: 503 });
      if (token && ![ `Bearer ${token}`, `Device ${token}` ].includes(req.headers.get("authorization") ?? "")) {
        return Response.json({ error: { code: "token_required" } }, { status: 401 });
      }
      // Machine-scoped requests proxy the same routes as local.
      const resource = /^\/api\/(?:machines\/([^/]+)\/)?(agents|session\/passive|tab\/create|workspace\/create|workspace\/directories|workspace\/prs?|pane\/(?:close|image|prompt)|fs\/(?:stat|file))$/.exec(url.pathname);
      if (resource?.[2] === "pane/image" && req.method === "POST") {
        return options.paneImage?.(resource[1] ?? "local", req) ?? Response.json({ path: "/tmp/paste.png" });
      }
      if (resource?.[2] === "pane/prompt" && req.method === "GET") {
        return Response.json(prompts.get(url.searchParams.get("pane_id") ?? "") ?? { prompt: null });
      }
      if (resource?.[2] === "tab/create" && req.method === "POST" && options.createTab) {
        return options.createTab(resource[1] ?? "local", req);
      }
      if (resource?.[2] === "workspace/create" && req.method === "POST" && options.createWorkspace) {
        return options.createWorkspace(resource[1] ?? "local", req);
      }
      if (resource?.[2] === "workspace/directories" && req.method === "GET" && options.directories) {
        return options.directories(resource[1] ?? "local", url.searchParams.get("path") ?? "", req);
      }
      if (resource?.[2] === "workspace/prs" && req.method === "GET" && options.pullRequests) {
        return options.pullRequests(resource[1] ?? "local", req);
      }
      if (resource?.[2] === "workspace/pr" && req.method === "GET" && options.pullRequest) {
        return options.pullRequest(resource[1] ?? "local", req);
      }
      if ((resource?.[2] === "fs/stat" || resource?.[2] === "fs/file") && req.method === "GET" && options.file) {
        return options.file(resource[1] ?? "local", resource[2] === "fs/stat" ? "stat" : "file", req);
      }
      if (resource?.[2] === "pane/close" && req.method === "POST") {
        const id = resource[1] ?? "local";
        if (options.closePane) return options.closePane(id, req);
        if ((options.role?.() ?? "drive") !== "drive") {
          return Response.json({ error: { code: "read_only" } }, { status: 403 });
        }
        return req.json().catch(() => null).then((body: unknown) => {
          const paneId = typeof body === "object" && body !== null && "pane_id" in body && typeof body.pane_id === "string"
            ? body.pane_id : "";
          if (!options.machines && id === "local") {
            if (!paneId || !roster.panes.some(p => p.pane_id === paneId)) {
              return Response.json({ error: { code: "pane_not_found" } }, { status: 404 });
            }
            replaceRoster({ ...roster, panes: roster.panes.filter(p => p.pane_id !== paneId) });
            return Response.json({ ok: true });
          }
          const snap = machines().machines.find(m => m.id === id)?.snapshot;
          if (!snap || !paneId || !snap.panes.some(p => p.pane_id === paneId)) {
            return Response.json({ error: { code: "pane_not_found" } }, { status: 404 });
          }
          snap.panes = snap.panes.filter(p => p.pane_id !== paneId);
          emit({ type: "session-changed" });
          for (const ws of sockets) notify(ws);
          return Response.json({ ok: true });
        });
      }
      if (resource && req.method === "GET") {
        const id = resource[1] ?? "local";
        if (resource[2] === "agents" && options.agents) return Response.json({ agents: options.agents(id) });
        if (resource[2] === "session/passive" && options.machines) {
          const snapshot = machines().machines.find(m => m.id === id)?.snapshot;
          return snapshot ? Response.json({ snapshot }) : new Response(null, { status: 404 });
        }
      }
      // Fork hosts only. Official Ovis answers 404.
      const github = /^\/api\/fork\/github\/(pulls?)$/.exec(url.pathname)?.[1];
      if (github && req.method === "GET" && options.github) return options.github(github, req);
      switch (route) {
        // Ovis host health route
        case "GET /api/health": return Response.json({ ok: true, version: "1.0.0", auth: { authenticated: true, role: options.role?.() ?? "drive" } });
        // Ovis host machine roster route
        case "GET /api/machines": return Response.json(machines());
        // Ovis host local session routes
        case "GET /api/session":
        case "GET /api/session/passive": {
          if (url.searchParams.get("targets") !== "1") return Response.json({ snapshot: roster });
          const refusals = Object.fromEntries(roster.panes.filter(p => p.agent === "codex" && p.agent_session && !binding(p.pane_id)).map(p =>
            [p.pane_id, { code: "unconfirmed", message: "Conversation not confirmed" }]));
          const targets = Object.fromEntries(roster.panes.map(p => [p.pane_id, options.targets?.(p.pane_id)]));
          return Response.json({ snapshot: roster, targets, refusals: { ...refusals, ...options.refusals } });
        }
        // Ovis host subscription limits route. Older hosts answer 404.
        case "GET /api/usage": return options.usage?.(req) ?? new Response(null, { status: 404 });
        // Ovis host voice input routes
        case "GET /api/voice": return Response.json({ configured: true });
        case "POST /api/voice/transcribe": return options.transcribe?.(req) ?? transcription(options.transcript);
        case "GET /api/pane/read": return Response.json({ read: { ...roster.panes.find(p => p.pane_id === url.searchParams.get("pane_id")),
          source: "visible", format: "text", truncated: false, text: options.visible?.() } });
        case "GET /api/pane/conversation": return Response.json(options.conversation?.() ?? { source: "scrollback", turns: [], unavailable: "no_reader" });
        // Ovis host seen receipts routes
        case "GET /api/seen": return Response.json({ finishes: options.finishes ?? [] });
        case "POST /api/seen": return req.json().catch(() => null).then(body => {
          log.seen.push(body);
          return Response.json({ error: { code: "read_only" } }, { status: 403 });
        });
        // Ovis host WebSocket upgrade route
        case "GET /ws":
          if (server.upgrade(req, { data: { id: String(++connection), machineId: url.searchParams.get("machine_id") ?? "local", watches: new Set<string>() } })) return;
          return new Response(null, { status: 400 });
        default: return new Response(null, { status: 404 });
      }
    },
    websocket: {
      data: {} as Connection,
      open(ws) {
        ws.data.terminal = new Terminal(frame => {
          if (frame.type === "role-ack" && options.manualRole) return;
          if (frame.type === "input-ready" && options.manualReady) return;
          if (frame.type === "pane-geometry" && options.manualGeometry) return;
          if ((frame.type === "input-result" || frame.type === "insert-result") && options.manualReceipt) return;
          send(ws, frame);
        }, () => ws.close(4008, "slow consumer"), options.silentAttach, options.geometry, options.replay);
        sockets.add(ws);
        const snap = options.machines ? machines().machines.find(m => m.id === (ws.data.machineId ?? "local"))?.snapshot ?? roster : roster;
        send(ws, { type: "features", features, connection: ws.data.id });
        send(ws, { type: "snapshot", snapshot: snap, features, connection: ws.data.id });
      },
      message(ws, raw) {
        const frame: ClientMessage = JSON.parse(raw.toString());
        options.trace?.(ws.data.id, frame);
        log.frames.push(frame);
        switch (frame.type) {
          // Prompt and conversation watch subscriptions
          case "prompt-watch": case "conversation-watch": {
            const key = `${frame.type}:${frame.pane_id}`;
            if (frame.enabled) ws.data.watches.add(key);
            else ws.data.watches.delete(key);
            break;
          }
          case "machine-events":
            ws.data.machines = frame.enabled ? frame.notify ? "notify" : "full" : undefined;
            notify(ws);
            break;
          case "ping": send(ws, { type: "pong", id: frame.id }); break;
          // Targeted submit receipts
          case "submit": {
            if (ws.data.terminal?.observe) return ws.data.terminal.receive(frame);
            if (dropSubmit) return ws.terminate();
            const { id, pane_id, expected_target } = frame;
            const pane = roster.panes.find(p => p.pane_id === pane_id);
            const ok = expected_target ? expected_target === binding(pane_id) : frame.agent_only && !!pane?.agent;
            const code = ok ? sendError : "pending_target_changed";
            const receipt = () => send(ws, { type: "submit-result", id, pane_id, ok: !code, code });
            if (options.beforeSubmitReceipt) void options.beforeSubmitReceipt().then(receipt);
            else receipt();
            break;
          }
          default: ws.data.terminal?.receive(frame);
        }
      },
      close(ws) { sockets.delete(ws); },
    },
  });
  function repaint(paneId: string) {
    const pane = roster.panes.find(p => p.pane_id === paneId);
    if (pane) pane.revision++;
  }
  return { url: server.url.origin, token, log, advance, emit, repaint, dropSubmit() { dropSubmit = true; }, drop(code: number) {
    for (const ws of sockets) ws.close(code);
  }, connections: () => sockets.size, async close() {
    await server.stop(true);
    // World speaks with its own engine, never through a host.
    if (log.requests.some(request => request.includes(" /api/speech"))) throw new Error("World asked the host for speech");
  } };
}
