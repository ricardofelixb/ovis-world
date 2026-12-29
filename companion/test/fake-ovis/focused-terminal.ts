import type { Send } from "../../src/ipc/server";
import { ovisDesk } from "../../src/ovis/desk";
import { focusedTerminal } from "../../src/terminal/focus";

export function focusedOvisTerminal(config: Parameters<typeof ovisDesk>[0], send: Send, blocked: () => boolean,
  binary?: (packet: Buffer) => void) {
  return focusedTerminal(ovisDesk(config), send, blocked, binary);
}
