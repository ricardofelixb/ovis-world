# e01s14: Live desk binding: real Ovis activity on the mascot, desk cues, board and rack

## 1. Identity

- Story: e01s14 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P0 · BCPs: 7 · Depends on: e01s03, e01s04, e01s11, e01s13
- Tasks ledger: `e01s14-tasks.yaml` · Story verify: `tools/integration.sh desk-binding`

## 2. User story

As Ricardo, I want the room to show exactly what my agents are doing, who needs me and how many helpers are at work, from across the room and up close, so I find the right desk at a glance and never see fake work.

## 3. Context

- Pixel Office cues to keep: apps/web/src/fork/office/layout.ts:177 boardFrames ('NAME SHIPPED <ago>' within 6 h, 'N HELPERS AT WORK', needs-you flag), scene.ts server rack (one blinking unit per working subagent), the 'need you' sign with count, Desk.tsx interns (subagents at the front of the parent desk), mug steam, nameplate.
- The world model (e01s03) provides keys, attention, needsYou, helpers and capabilities.
- The `seen` share is owner-only on the host (apps/host/routes/dispatch-table.contract.test.ts:255). packages/sdk/host-panes.ts:265 shareSeen treats 403/404 as a no-op.

## 4. Scope delta (ADDED)

- game/core/presentation/desk_binder.gd: assigns agents to desk slots by agent key (stable across restarts via user://desk_assignments.cfg), drives MascotState and desk cues
- Desk cues: lamp warmth (needs you = warm amber pulse once, then steady), brass flag raised for needsYou, nameplate text with status dot (filled/hollow), monitor spill colour from real terminal output only, mug steam only while working
- Operations board under the oculus: a physical split-flap board (rows per agent: name, machine, state, age) with flaps flipping only on real changes, plus the 'NEED YOU n' header and the SHIPPED/HELPERS news line from boardFrames semantics
- Helper rack in the server niche: one unit per working helper (parent_pane_id), green status LED blinking with real helper activity
- Distant desk policy: beyond 8 m or unfocused, a desk receives status-only updates (no terminal stream, no typing intensity); the monitor shows a static last-known status card
- Seen: when the user focuses a desk with a done-unseen finish, the companion calls shareSeen once with 'new'; a refusal is a silent no-op

## 5. Dependencies and packages

- [OK] @ovis/sdk host-panes shareSeen via companion/src/ovis

## 6. Impact: dependents and test gaps

- Dependents: e01s15 (focus starts the watch), e01s16 (wayfinding), e01s17 (board flutter and bell sounds), e01s20 (mirroring).
- Fork behaviour mirrored: boardFrames, speciesOf/moodOf, the server rack and interns. Test gaps covered: no fake activity (cues off without real events), seen mirrored from other clients, helpers appear and leave.

## 7. Design

- Every cue maps from a model field. Tests replay scenarios and assert that cue on/off follows the field exactly (no timers that fabricate activity).
- Typing intensity = bytes/s from the observed pane's real output (e01s15) for the focused desk only. Unfocused working desks show the thinking/working pose without typing, since the room doesn't stream their terminals.
- The slice has one hero desk. Additional agents in e01 get a row on the board and a unit in the rack but no desk. The board row lets the user 'call' the agent to the Reading Room desk (re-binding the desk to that key), so any agent can be met at the hero desk.
- Desk assignment persistence is local presentation only and never written to Ovis.

Reason for Depth:
- One binder for desk, board and rack keeps the 'every cue from a model field' rule in one place where tests can check it.

## 8. Interfaces and data

- `DeskBinder.bind(slot: StringName, agent_key: String) -> void`
- `signal needs_you_changed(count: int)`

## 9. Quality bar

- At 10 m from the lift, the desk needing attention is identifiable in a fixed shot by flag + lamp + board (agent inspection in e01s16's wayfinding record).
- Board flaps sound and move only on real changes.

## 10. Performance budget

- Status updates for 50 agents (stress fixture) cost ≤ 0.5 ms per frame.

## 11. Comfort, accessibility and privacy

- Never colour alone: flag, lamp, nameplate text and the board's words carry each state.
- The board shows agent labels and states only, never terminal content.

## 12. Failure modes

- Model stale (link reconnecting): every cue dims to the stale look and the board header shows 'RECONNECTING'.
- Seen share refused: no-op, the finish stays unseen elsewhere.

## 13. Cross-platform

- Engine-only, plus the companion's SDK call.

## 14. Test strategy

Automated evidence:
- tools/godot-test.sh game/tests/presentation
- tools/integration.sh desk-binding (night-shift, reconnect, helpers scenarios)

Manual acceptance:
- verify-script: the implementing agent runs World read-only against the configured Ovis for 10 minutes and compares each desk, board row and rack count with `sessions.list` and pane-status read by a second SDK client every 30 s, written to review/approvals/e01s14-live-mirror.yaml (kind experience, evidence_kind local-live-test). Without a configured Ovis the record says the live check wasn't exercised.

## 15. Steps

1. Desk binder with persisted assignments and the call-to-desk action → verify: `tools/godot-test.sh game/tests/presentation/binder`
2. Desk cues from model fields with no-fake-activity tests → verify: `tools/godot-test.sh game/tests/presentation/cues`
3. Split-flap operations board with boardFrames semantics → verify: `tools/godot-test.sh game/tests/presentation/board`
4. Helper rack and distant desk policy → verify: `tools/godot-test.sh game/tests/presentation/rack`
5. Seen share on focus, end-to-end scenarios → verify: `tools/integration.sh desk-binding`
6. Live read-only mirror check → verify: `tools/review-check.sh review/approvals/e01s14-live-mirror.yaml`

## 16. Out of scope

- Multiple desks with their own mascots (roadmap e02).
- Answering prompts (roadmap e02).

## 17. Acceptance criteria

- **AC1.** With no events, no desk shows typing, steam, spill or board flips (scenario assertion).
- **AC2.** Blocked raises the flag, warms the lamp and increments NEED YOU. Clearing it lowers them, all within 250 ms of the model patch.
- **AC3.** Done-unseen plays one celebration, the board shows 'NAME SHIPPED <ago>', and focusing the desk sends one shareSeen('new'). A 403 is a no-op.
- **AC4.** A finish marked seen by another client clears the done-unseen cue without World sending anything.
- **AC5.** Each working helper lights one rack unit, and helpers leaving switch units off.
- **AC6.** Unfocused desks never receive terminal streams (fake host log shows no attach for them).
- **AC7.** The live mirror check is recorded with honest evidence labels and matching hashes.

## 18. Verification Script (Step-by-Step)

1. Run `tools/integration.sh desk-binding`.
2. verify-script: run World read-only against the configured Ovis for 10 minutes beside a second SDK client and write review/approvals/e01s14-live-mirror.yaml.
3. Run `tools/review-check.sh review/approvals/e01s14-live-mirror.yaml`.

## 19. Risks

- P0: a cue suggests activity that isn't real. Mitigation: field-mapped cues with scenario assertions.
- Seen semantics differ from the web's. Mitigation: mirror the web rule (only on actual focus) and test against a done finish.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: one hero desk in e01; other agents appear on the board and rack and can be called to the hero desk
