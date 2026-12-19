import type { Send } from "../ipc/server";
import type { AgentRecord, WorldModel } from "../model";
import { observePane } from "../ovis/observe";
import { interaction } from "../ovis/interaction";
import type { TerminalAction, TerminalInput } from "./input";
import { TerminalScreen } from "./screen";
import { localTheme } from "./theme";

export function focusedTerminal(config: Parameters<typeof observePane>[0], send: Send, blocked: () => boolean) {
  const theme = localTheme();
  let key: string | null = null;
  let current: AgentRecord | undefined;
  let stop: (() => void) | undefined;
  let screen: TerminalScreen | undefined;
  let peer: ReturnType<typeof interaction> | undefined;
  let observeOnly = false;
  let drive = false;
  const safe = () => drive && !!current && !current.pendingPrompt && current.attention !== "blocked";
  const state = (agent_key: string, input_id = "", message = "Terminal input unavailable") =>
    send({ type: "terminal.state", agent_key, input_id, ready: !!input_id, message });

  const input: typeof update & TerminalInput & {
    focusedLead(agent_key: string): AgentRecord | undefined;
    action(msg: TerminalAction): void;
  } = Object.assign(update, {
    focusedLead: (agent_key: string) => agent_key === key && !observeOnly ? current : undefined,
    inputId: (agent_key: string) => agent_key === key ? peer?.inputId() : undefined,
    insert: async (agent_key: string, input_id: string, text: string, owner: AbortSignal) =>
      agent_key === key && !!peer && peer.insert(input_id, text, owner, safe),
    action(msg: TerminalAction) {
      if (msg.type === "terminal.begin" && (!drive || !peer || msg.agent_key !== key)) return state(msg.agent_key);
      if (msg.agent_key !== key) return;
      switch (msg.type) {
        case "terminal.begin": return peer?.begin();
        case "terminal.end": return peer?.end();
        case "terminal.key": return peer?.key(msg, safe());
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
    // Losing a parent, following a new conversation or reconnecting is not a
    // new desk selection. Only leaving this focus can lift the helper restriction.
    const wasObserver = observeOnly;
    observeOnly = (focus === key && observeOnly) || !!(next?.helper || next?.parentKey);
    if (next?.freshness !== "live" || world.needsSnapshot) next = undefined;
    key = focus;
    current = next;
    drive = !!(!observeOnly && next?.agentKind && next.terminalId && world.machines[next.machineId]?.drive);
    if (previous && next && wasObserver === observeOnly && next.key === previous.key &&
        next.paneId === previous.paneId && next.agentKind === previous.agentKind &&
        next.terminalId === previous.terminalId && next.target?.binding === previous.target?.binding) {
      if (!drive) peer?.lose();
      return;
    }
    stop?.();
    stop = screen = peer = undefined;
    if (!next) return;
    if (previous) send({ type: "desk.terminal.status", agent_key: focus, message: "Session changed", next_agent_key: next.key });
    key = next.key;
    screen = new TerminalScreen(key, send, blocked, theme);
    if (!observeOnly) peer = interaction(config, next, screen, input, (id, message) => {
      // Explicit defocus already revoked the game grant. A late denial from
      // teardown would instead cancel a fresh resume on the same pane.
      if (key === next.key) state(next.key, id, message);
    });
    stop = observePane(config, next, screen, peer);
  }
  return input;
}
