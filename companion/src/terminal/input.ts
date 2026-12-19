import type { ConversationResponse } from "../ovis/protocol";
import type { AgentRecord } from "../model";

export type TerminalKey = {
  type: "terminal.key"; agent_key: string; input_id: string; key: string; text: string;
  shift: boolean; ctrl: boolean; alt: boolean; speak: boolean;
};
export type TerminalWheel = {
  type: "terminal.wheel"; agent_key: string; input_id: string; delta: number; col: number; row: number;
  shift: boolean; ctrl: boolean; alt: boolean;
};
export type TerminalResize = {
  type: "terminal.resize"; agent_key: string; cols: number; rows: number;
};
export type TerminalAction = TerminalKey | TerminalWheel | TerminalResize
  | { type: "terminal.scroll"; agent_key: string; lines: number }
  | { type: "terminal.begin" | "terminal.end"; agent_key: string };

export interface NativeEnter {
  agent: AgentRecord;
  input_id: string;
  signal: AbortSignal;
  speak: boolean;
  // Only compare a NEW user turn after this pre-Enter baseline. No evidence means no attribution.
  evidence?: { before: ConversationResponse; matches(text: string): boolean };
}

export interface TerminalInput {
  // Capture at clip start. Pass that id and the take's cancellation signal once, on final only.
  inputId(agent_key: string): string | undefined;
  insert(agent_key: string, input_id: string, text: string, owner: AbortSignal): Promise<boolean>;
  // Assign on focusedTerminal's return value. A receipt means bytes delivered, not a confirmed turn.
  onEnter?: (event: NativeEnter) => void;
}
