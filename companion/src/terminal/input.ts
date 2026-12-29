export type TerminalKey = {
  type: "terminal.key"; agent_key: string; input_id: string; key: string; text: string;
  shift: boolean; ctrl: boolean; alt: boolean;
};
export type TerminalWheel = {
  type: "terminal.wheel"; agent_key: string; input_id: string; delta: number; col: number; row: number;
  shift: boolean; ctrl: boolean; alt: boolean;
};
export type TerminalGrid = { cols: number; rows: number };
export const validTerminalGrid = (cols?: number, rows?: number) => cols !== undefined && rows !== undefined &&
  Number.isSafeInteger(cols) && cols >= 1 && cols <= 1000 &&
  Number.isSafeInteger(rows) && rows >= 1 && rows <= 500 && cols * rows <= 50000;
export type TerminalResize = { type: "terminal.resize"; agent_key: string } & TerminalGrid;
export type TerminalBegin = { type: "terminal.begin"; agent_key: string } &
  (TerminalGrid | { cols?: never; rows?: never });
export type TerminalAction = TerminalKey | TerminalWheel | TerminalResize
  | { type: "terminal.scroll"; agent_key: string; lines: number }
  | TerminalBegin | { type: "terminal.end"; agent_key: string };

export interface TerminalInput {
  // Capture at clip start. Pass that id and the take's cancellation signal once, on final only.
  inputId(agent_key: string): string | undefined;
  insert(agent_key: string, input_id: string, text: string, owner: AbortSignal): Promise<boolean>;
}
