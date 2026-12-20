import { createHash } from "node:crypto";
import { createHttpTransport, createNativeClient, type HttpTransportOptions, type OvisChannel } from "@ovis/sdk/core";
import { TERMINAL_ZSTD } from "@ovis/protocol/terminal-zstd";
import { paneSessionKey, sameAgentSession } from "@ovis/protocol/live-session";
import type { AgentRecord } from "../model";
import type { TerminalInput, TerminalKey, TerminalWheel } from "../terminal/input";
import type { TerminalScreen } from "../terminal/screen";
import { insertTextProblem, type ClientMessage, type ConversationResponse, type ServerFeature, type ServerMessage } from "./protocol";
import { canDrive } from "./send";

type Write = Extract<ClientMessage, { type: "input" | "keys" }> | Omit<Extract<ClientMessage, { type: "insert" }>, "id">;

// Shares the observer's attachment. Neither a reconnect nor an unsolicited role or
// input-ready frame can start an interaction. Only receipts survive a write, never keys.
export function interaction(config: HttpTransportOptions, agent: AgentRecord, screen: TerminalScreen,
  hooks: TerminalInput, state: (id: string, message: string) => void) {
  const { paneId: pane_id } = agent;
  const transport = createHttpTransport(config);
  const pc = createNativeClient({ transport }, agent.machineId);
  const session = pc.sessions.get(pane_id);
  let socket: OvisChannel | undefined;
  let features = new Set<ServerFeature>();
  let grid: { cols: number; rows: number } | undefined;
  let fixed = false, resized = false;
  let pendingResize: { cols: number; rows: number } | undefined;
  let sentResize: { cols: number; rows: number } | undefined;
  let observed = false, painted = false, disconnected = false, seated = false;
  screen.onFirstGrid = () => { painted = true; promote(); };
  let phase: "observe" | "request" | "attach" | "check" | "ready" | "release" = "observe";
  let owner: AbortController | undefined;
  let timer: ReturnType<typeof setTimeout> | undefined;
  let id: string | undefined, occupant: string | undefined;
  let verified: string | undefined;
  let checking = false, dirty = false;
  let next = 0;
  const pending = new Map<number, { insert: boolean; finish(ok: boolean): void }>();
  let draft: ReturnType<typeof draftEvidence> | null | undefined;

  function send(frame: ClientMessage) {
    try { return socket?.send(frame) === true; } catch { return false; }
  }
  function releaseSize() {
    if (!resized) return;
    resized = false;
    sentResize = undefined;
    if (!fixed && phase === "ready") send({ type: "release-size", pane_id });
  }
  function lose(message = "Terminal input unavailable") {
    if (!owner) return;
    const old = owner;
    owner = id = occupant = draft = verified = undefined;
    pendingResize = sentResize = undefined;
    checking = dirty = false;
    clearTimeout(timer);
    old.abort();
    for (const receipt of pending.values()) receipt.finish(false);
    if (phase !== "observe" && phase !== "release") {
      releaseSize();
      phase = "release";
      if (!send({ type: "role", mode: "observe" })) socket?.close();
    }
    state("", message);
  }
  function closed() {
    releaseSize();
    socket = grid = undefined;
    fixed = resized = false;
    pendingResize = sentResize = undefined;
    phase = "observe";
    disconnected = true;
    painted = observed = false;
    features.clear();
    lose();
  }
  const supportsInput = () => features.has("input-ready") && features.has("input-receipt");
  function promote() {
    if (!owner || phase !== "observe" || !observed || !painted || !grid) return;
    if (!supportsInput()) return lose();
    phase = "request";
    if (!send({ type: "role", mode: "interact" })) return lose();
    if (!checking && !verified) void check(owner.signal);
  }
  function begin() {
    if (seated) return;
    seated = true;
    if (disconnected || (phase !== "observe" && phase !== "release")) return state("", "Terminal input unavailable");
    owner = new AbortController();
    timer = setTimeout(lose, 8000);
    // Verify over HTTP while the socket finishes its observe and interact handshake.
    void check(owner.signal);
    promote();
  }

  // The host has no expected_target on insert or keyboard frames. Recheck the
  // foreground agent immediately before insertion; a same-PTY switch can still
  // race the write. A missing conversation binding alone doesn't mean shell.
  async function verify(signal: AbortSignal, dictate: boolean) {
    const [drive, rows, panes, prompt] = await Promise.all([canDrive(transport, signal), pc.sessions.list({ signal }),
      pc.terminals.list({ passive: true, signal }), dictate ? session.prompt({ signal }) : undefined]);
    if (signal.aborted) return;
    const row = rows.find(r => r.paneId === pane_id);
    const pane = panes.find(p => p.pane_id === pane_id);
    if (!drive || !pane || !row || !agent.agentKind || row.agent !== agent.agentKind ||
        pane.agent !== row.agent || row.terminalId !== agent.terminalId || pane.terminal_id !== agent.terminalId ||
        !sameAgentSession(row.session, pane.agent_session) || row.target?.binding !== agent.target?.binding ||
        (row.target && (row.target.machineId !== pc.id || row.target.paneId !== pane_id)) ||
        (occupant && paneSessionKey(pane) !== occupant)) {
      lose(drive ? "Session changed" : "Terminal is read-only");
      return;
    }
    if (dictate && (prompt?.prompt !== null || prompt.restored || row.status === "blocked" || pane.agent_status === "blocked")) return;
    return paneSessionKey(pane);
  }
  function applyResize(cols: number, rows: number) {
    if (phase !== "ready" || fixed || !owner) return;
    if (grid && grid.cols === cols && grid.rows === rows) return;
    if (sentResize && sentResize.cols === cols && sentResize.rows === rows) return;
    if (send({ type: "resize", pane_id, cols, rows })) {
      resized = true;
      sentResize = { cols, rows };
    }
  }
  function grant() {
    if (!owner || phase !== "check" || checking || dirty || !verified || !painted) return;
    clearTimeout(timer);
    phase = "ready";
    occupant = verified;
    id = crypto.randomUUID();
    state(id, "");
    if (pendingResize) {
      const nextSize = pendingResize;
      pendingResize = undefined;
      applyResize(nextSize.cols, nextSize.rows);
    }
  }
  async function check(signal: AbortSignal) {
    if (checking) {
      dirty = true;
      return;
    }
    checking = true;
    try {
      while (!signal.aborted) {
        dirty = false;
        verified = undefined;
        const identity = await verify(signal, false).catch(() => undefined);
        if (signal.aborted) return;
        if (!identity) {
          lose(phase === "ready" ? "Session changed" : undefined);
          return;
        }
        verified = identity;
        if (!dirty) break;
      }
    } finally {
      if (owner?.signal === signal) checking = false;
    }
    if (!signal.aborted) grant();
  }

  function frame(channel: OvisChannel, f: ServerMessage) {
    socket = channel;
    if (f.type === "features" || f.type === "snapshot") {
      if (f.features) {
        features = new Set(f.features);
        if (!supportsInput()) return lose();
      }
      if (f.type === "snapshot") {
        const pane = f.snapshot.panes.find(p => p.pane_id === pane_id);
        if (!pane || pane.terminal_id !== agent.terminalId || (occupant && paneSessionKey(pane) !== occupant)) lose();
      }
      return;
    }
    if (f.type === "pane-moved" && f.from === pane_id) {
      resized = false;
      return lose("Session changed");
    }
    if (f.type === "session-changed") {
      if (owner) void check(owner.signal);
      return;
    }
    if (f.type === "role-ack") {
      if (phase === "release" && f.mode === "observe") {
        phase = "observe";
        promote();
      } else if (phase === "request" && f.mode === "interact" && grid) {
        phase = "attach";
        if (!send({ type: "attach", pane_id, ...grid, keep_size: true, flow_control: "ack", compress: TERMINAL_ZSTD })) lose();
      } else if (phase !== "release") lose("Terminal is read-only");
      return;
    }
    if (!("pane_id" in f) || f.pane_id !== pane_id) return;
    if (f.type === "pane-geometry") {
      grid = { cols: f.cols, rows: f.rows };
      sentResize = undefined;
      fixed = Boolean(f.fixed);
      if (fixed) {
        pendingResize = undefined;
        resized = false;
      }
    }
    if (f.type === "input-ready" || f.type === "output-recovering") {
      if (f.type !== "input-ready" || (f.ready !== undefined && f.ready !== true)) {
        observed = false;
        return lose();
      }
      if (phase === "observe") {
        disconnected = false;
        observed = true;
        promote();
      } else if (phase === "attach" && owner) {
        phase = "check";
        grant();
      }
    }
    if (f.type === "input-result" || f.type === "insert-result") {
      const receipt = pending.get(f.id);
      if (!receipt || receipt.insert !== (f.type === "insert-result")) return;
      receipt.finish(f.ok === true);
      if (f.ok !== true && !receipt.insert) lose("Key not delivered");
    }
  }

  function write(request: Write, done?: (ok: boolean) => void) {
    const number = ++next;
    const timeout = setTimeout(() => lose("Input delivery unknown"), 5000);
    pending.set(number, { insert: request.type === "insert", finish(ok) {
      clearTimeout(timeout);
      pending.delete(number);
      done?.(ok);
    } });
    if (pending.size > 512 || !send({ ...request, id: number })) return lose();
    screen.scroll(0);
  }

  // Only a literal, append-only sequence can be matched. Edits, history and
  // control chords make it ambiguous. Retain a digest, never a second composer.
  function draftEvidence(signal: AbortSignal) {
    const hash = createHash("sha256");
    let before: ConversationResponse | undefined;
    void session.read({ prompts: 2, signal: AbortSignal.any([signal, AbortSignal.timeout(1800)]) })
      .then(value => { before = value; }, () => {});
    return { hash, evidence() {
      if (!before?.history_id || before.unavailable || before.source === "scrollback") return;
      const digest = hash.digest("hex");
      return { before, matches: (text: string) => createHash("sha256").update(text).digest("hex") === digest };
    } };
  }
  function append(text: string) {
    if (!hooks.onEnter || !owner || !agent.target || draft === null) return;
    draft ??= draftEvidence(owner.signal);
    draft.hash.update(text);
  }
  function key(msg: TerminalKey, safe: boolean) {
    if (!owner || !id || msg.input_id !== id) return;
    const { key, ctrl, shift, alt, speak } = msg;
    const text = screen.encode(msg);
    if (!text) return;
    if (!safe) draft = null;
    if (key === "Enter" && !shift && !alt && !ctrl) {
      // Insert can be refused without closing this keyboard session. Don't
      // capture its digest for Enter while its delivery is still uncertain.
      const evidence = speak && !Array.from(pending.values()).some(r => r.insert) ? draft?.evidence() : undefined;
      const event = { agent, input_id: id, signal: owner.signal, speak, evidence };
      draft = undefined;
      const through = next;
      return write({ type: "input", pane_id, text }, ok => {
        if (!ok) return;
        if (Array.from(pending.keys()).some(n => n <= through)) event.evidence = undefined;
        hooks.onEnter?.(event);
      });
    }
    if (key === "") append(text);
    else if (key === "Enter" && shift && !ctrl && !alt) append("\n");
    else draft = null;
    if (!features.has("terminal-modes") && features.has("keys-receipt") && !shift && !alt && !ctrl && /^(Left|Right|Up|Down)$/.test(key)) {
      return write({ type: "keys", pane_id, keys: [key.toLowerCase()] });
    }
    write({ type: "input", pane_id, text });
  }
  function wheel(msg: TerminalWheel) {
    if (!owner || !id || msg.input_id !== id) return;
    const text = screen.encodeWheel(msg);
    if (!text) return screen.scroll(msg.delta * 3);
    write({ type: "input", pane_id, text });
  }
  function resize(cols: number, rows: number) {
    if (!owner || fixed) return;
    if (!Number.isSafeInteger(cols) || cols < 1 || cols > 1000 ||
        !Number.isSafeInteger(rows) || rows < 1 || rows > 500 || cols * rows > 50000) return;
    if (phase === "ready") {
      pendingResize = undefined;
      applyResize(cols, rows);
    } else {
      pendingResize = { cols, rows };
    }
  }
  async function insert(input_id: string, text: string, take: AbortSignal, safe: () => boolean) {
    if (!owner || !id || input_id !== id || !features.has("terminal-insert") || take.aborted || !safe() ||
        insertTextProblem(text) || /[\u2028\u2029]/.test(text)) return false;
    const signal = AbortSignal.any([owner.signal, take, AbortSignal.timeout(5000)]);
    const identity = await verify(signal, true).catch(() => undefined);
    if (!identity || signal.aborted || !features.has("terminal-insert") || !safe()) return false;
    append(text);
    return new Promise<boolean>(resolve => write({ type: "insert", pane_id, text }, ok => {
      if (!ok) draft = null;
      resolve(ok && !signal.aborted && safe());
    }));
  }
  return { frame, closed, begin, lose, end() { seated = false; lose(""); }, key, wheel, resize, insert, inputId: () => id };
}
