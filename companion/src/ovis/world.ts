import type { LiveSession } from "@ovis/sdk/sessions";

export type { LiveSession };
export type { MachineState } from "@ovis/protocol/machines";
export { backgroundTerminal } from "./extensions/fork";
export { knownStatus, rollupStatus, seenTurnOf, shownStatusOfWord, type KnownStatus } from "@ovis/protocol/attention";
export { seenFinishBody, seenFinishKey, type SeenFinish } from "@ovis/protocol/seen";

export function deskRefusal(row: LiveSession) {
  // This host setting prevents binding a conversation. A fresh Codex pane
  // still supports verified previews and agent-only messages without a target.
  if (row.agent === "codex" && row.target === null && row.session == null &&
      row.targetRefusal?.code === "codex_target_off") return null;
  return row.targetRefusal;
}
