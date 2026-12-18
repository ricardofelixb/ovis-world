import type { Send } from "../ipc/server";
import type { AgentRecord, WorldModel } from "../model";
import { observePane } from "../ovis/observe";
import { TerminalScreen } from "./screen";

export function focusedTerminal(config: Parameters<typeof observePane>[0], send: Send, blocked: () => boolean) {
  let key: string | null = null;
  let current: AgentRecord | undefined;
  let stop: (() => void) | undefined;

  function update(world: WorldModel, focus = key) {
    const previous = current;
    let next = focus ? world.agents[focus] : undefined;
    // A conversation can move to another pane, or the same terminal can
    // select a new conversation. Never follow a reused pane ID alone.
    if (previous && focus === key && next?.freshness === "away") {
      next = Object.values(world.agents).find(a => a.freshness === "live" && a.machineId === previous.machineId &&
        a.paneId === previous.paneId && a.terminalId === previous.terminalId);
    }
    if (next?.freshness !== "live" || world.needsSnapshot) next = undefined;
    key = focus;
    if (previous && next && next.key === previous.key && next.paneId === previous.paneId &&
        next.terminalId === previous.terminalId && next.target?.binding === previous.target?.binding) return;
    stop?.();
    stop = undefined;
    current = next;
    if (!next) return;
    if (previous) send({ type: "desk.terminal.status", agent_key: focus, message: "Session changed", next_agent_key: next.key });
    key = next.key;
    stop = observePane(config, next, new TerminalScreen(key, send, blocked));
  }
  return update;
}
