import type { Send } from "../ipc/server";
import type { AgentRecord, WorldModel } from "../model";
import type { TerminalAction, TerminalGrid, TerminalInput, TerminalKey, TerminalWheel } from "./input";
import { TerminalScreen } from "./screen";
import { localTheme } from "./theme";

const SCREEN_LIMIT = 4;

function sameDesk(a: AgentRecord, b: AgentRecord) {
  return a.key === b.key && a.machineId === b.machineId && a.paneId === b.paneId &&
    a.terminalId === b.terminalId && a.agentKind === b.agentKind && a.target?.binding === b.target?.binding;
}

type Peer = {
  begin(grid?: TerminalGrid): void;
  end(): void;
  lose(): void;
  key(msg: TerminalKey): void;
  wheel(msg: TerminalWheel): void;
  resize(cols: number, rows: number): void;
  insert(id: string, text: string, owner: AbortSignal, safe: () => boolean): Promise<boolean>;
  inputId(): string | undefined;
};
type TerminalLoss = (machineId: string, paneId?: string) => void;
type DeskBackend = {
  attach(agent: AgentRecord, screen: TerminalScreen, state: (id?: string, message?: string) => void,
    mirror?: boolean): { peer: Peer; stop(): void };
  sync?(connected: string[]): void;
  dispose?(): void;
};
export type DeskBackendFactory = (lost: TerminalLoss, theme: ReturnType<typeof localTheme>) => DeskBackend;

export function focusedTerminal(backend: DeskBackendFactory, send: Send, blocked: () => boolean, binary?: (packet: Buffer) => void) {
  const theme = localTheme();
  const { attach, sync, dispose } = backend(lost, theme);
  // In insertion order, including the focused desk as the newest entry.
  const desks = new Map<string, { agent: AgentRecord; screen: TerminalScreen }>();
  let seq = 0;
  function evict(id: string, message?: string) {
    desks.get(id)?.screen.clear(message);
    desks.delete(id);
  }
  function lost(machineId: string, paneId?: string) {
    for (const [id, { agent }] of desks) {
      if (agent.machineId !== machineId || (paneId !== undefined && paneId !== agent.paneId)) continue;
      if (id === key) {
        stop?.();
        stop = screen = peer = current = undefined;
        key = null;
        evict(id, "Terminal closed");
      } else evict(id);
    }
  }
  let key: string | null = null;
  let current: AgentRecord | undefined;
  let stop: (() => void) | undefined;
  let screen: TerminalScreen | undefined;
  let peer: Peer | undefined;
  let drive = false;
  const safe = () => drive && !!current && !current.pendingPrompt && current.attention !== "blocked";
  const state = (agent_key: string, input_id = "", message = "Terminal input unavailable") =>
    send({ type: "terminal.state", agent_key, input_id, ready: !!input_id, message });

  const input: typeof update & TerminalInput & {
    lost: TerminalLoss;
    dispose(): void;
    focusedAgent(agent_key: string): AgentRecord | undefined;
    action(msg: TerminalAction): void;
  } = Object.assign(update, {
    lost,
    dispose() {
      key = null;
      stop?.();
      for (const id of desks.keys()) evict(id);
      stop = screen = peer = current = undefined;
      dispose?.();
    },
    focusedAgent: (agent_key: string) => agent_key === key ? current : undefined,
    inputId: (agent_key: string) => agent_key === key ? peer?.inputId() : undefined,
    insert: async (agent_key: string, input_id: string, text: string, owner: AbortSignal) =>
      agent_key === key && !!peer && peer.insert(input_id, text, owner, safe),
    action(msg: TerminalAction) {
      if (msg.type === "terminal.begin" && (!drive || !peer || msg.agent_key !== key)) return state(msg.agent_key);
      if (msg.agent_key !== key) return;
      switch (msg.type) {
        case "terminal.begin": return peer?.begin(msg.cols === undefined ? undefined : { cols: msg.cols, rows: msg.rows });
        case "terminal.end": return peer?.end();
        case "terminal.key": return peer?.key(msg);
        case "terminal.wheel": return peer?.wheel(msg);
        case "terminal.resize": return drive ? peer?.resize(msg.cols, msg.rows) : undefined;
        case "terminal.scroll": return screen?.scroll(msg.lines);
      }
    },
  });

  function update(world: WorldModel, focus = key) {
    const previous = current;
    let next = focus ? world.agents[focus] : undefined;
    // A conversation can move to another pane, or the same terminal can
    // select a new conversation. Never follow a reused pane ID alone.
    if (previous && focus === key && next?.freshness === "away") {
      next = Object.values(world.agents).find(a => a.freshness === "live" && a.machineId === previous.machineId &&
        a.paneId === previous.paneId && a.terminalId === previous.terminalId);
    }
    const connected = Object.values(world.machines).filter(m => m.state === "connected" && m.freshness === "live");
    const live = (a?: AgentRecord) => a?.freshness === "live" && !world.needsSnapshot && connected.some(m => m.id === a.machineId);
    if (!live(next)) next = undefined;
    const replacement = previous && focus === key;
    const unchanged = previous && next && sameDesk(previous, next);
    key = focus;
    current = next;
    drive = !!(next?.agentKind && next.terminalId && world.machines[next.machineId]?.drive);
    if (!unchanged) {
      stop?.();
      if (!replacement) screen?.park();
      stop = screen = peer = undefined;
    }
    for (const [id, { agent }] of desks) {
      const record = world.agents[id];
      if (!record || !live(record) || !sameDesk(agent, record)) evict(id);
    }
    sync?.(connected.map(m => m.id));
    if (unchanged) {
      if (!drive) peer?.lose();
      return;
    }
    if (!next) return;
    if (replacement) send({ type: "desk.terminal.status", agent_key: focus, message: "Session changed", next_agent_key: next.key });
    key = next.key;
    screen = desks.get(key)?.screen ?? new TerminalScreen(key, send, blocked, theme, binary, () => ++seq);
    desks.delete(key);
    desks.set(key, { agent: next, screen });
    if (desks.size > SCREEN_LIMIT) evict(desks.keys().next().value!);
    screen.repaint();
    ({ peer, stop } = attach(next, screen, (id, message) => {
      // Explicit defocus already revoked the game grant. A late denial from
      // teardown would instead cancel a fresh resume on the same pane.
      if (key === next.key) state(next.key, id, message);
    }, world.machines[next.machineId]?.terminalMirror));
  }
  return input;
}
