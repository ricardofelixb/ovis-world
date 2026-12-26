export type { ClientMessage, ServerFeature, ServerMessage } from "@ovis/protocol/socket-frames";
export type { MachineRoster, SessionSnapshot } from "@ovis/protocol/protocol";
export type { PanePromptResponse } from "@ovis/protocol/pane-prompt";
export {
  awaitingCodexReply, awaitingClaudeReply, PREVIEW_REPLAY_MS, type ConversationResponse, type ConversationTurn,
} from "@ovis/protocol/conversation";
export { cutText } from "@ovis/protocol/cut-text";
export { patchFiles, patchText } from "@ovis/protocol/patch";
export { insertTextProblem } from "@ovis/protocol/terminal-insert";
export { TERMINAL_ZSTD_MIN_BYTES } from "@ovis/protocol/terminal-zstd";
// Upstream Ovis retired hosted voice input; keep the NDJSON event contract for older hosts.
export type VoiceEvent =
  | { type: "delta"; text: string }
  | { type: "done"; text: string }
  | { type: "polished"; text: string }
  | { type: "error"; code?: string; message: string };
export { drivenHere, machinePath } from "@ovis/protocol/machines";
export { imageMention } from "@ovis/protocol/attachments";
export { sameAgentSession, sessionBinding } from "@ovis/protocol/live-session";
export { fileUriPath } from "@ovis/protocol/fileUri";
export type { FileInfo, FileKind } from "@ovis/protocol/files";
