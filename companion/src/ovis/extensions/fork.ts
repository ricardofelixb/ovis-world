import { OTHER_WORKSPACE_ID } from "@ovis/hc/snapshot";

/** Fork-only workspace ID for hidden terminals (`ovis.view=hidden`). */
export const HIDDEN_WORKSPACE_ID = "ovis-hidden";

/** Synthetic workspaces are never offered as hire targets. */
export function syntheticWorkspace(id: string): boolean {
  return id === OTHER_WORKSPACE_ID || id === HIDDEN_WORKSPACE_ID;
}

/** Fork hosts report a runner's role on each pane; upstream panes have no such field. */
export function paneAgentRole(pane: object): unknown {
  return (pane as { agent_role?: unknown }).agent_role;
}

/** `ovis.view=work`: background job runners are never exposed as readable agents. */
export function backgroundTerminal(labels: Readonly<Record<string, string>> | undefined): boolean {
  return labels?.["ovis.view"] === "work";
}
