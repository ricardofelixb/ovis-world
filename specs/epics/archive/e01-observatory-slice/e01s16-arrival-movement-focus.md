# e01s16: Arrival, movement, focus, in-world feedback, comfort and accessibility (desktop)

## 1. Identity

- Story: e01s16 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P1 · BCPs: 7 · Depends on: e01s09, e01s14, e01s15
- Tasks ledger: `e01s16-tasks.yaml` · Story verify: `tools/review-check.sh review/approvals/e01s16-experience.yaml`

## 2. User story

As Ricardo arriving at 11 PM, I want the lift doors to open on my workspace, see at once who needs me, walk there naturally, sit at the guest stool and have the terminal framed for reading, with gentle feedback and settings that suit my body and senses, so being there feels effortless.

## 3. Context

- vision.md Arrival: black with rain sound, walnut lift cab, floor indicator 39→41 tracking the companion connecting and the model arriving, 'Ovis unreachable, retrying' when it can't, doors part with a low chime, facing down the meridian with the Reading Room desk right of frame.
- vision.md interaction principles: in-world first, readable at 10 m and legible at the stool, restraint (warm rim and nameplate lift on hover, audio duck and framing ease on focus), no floating arrows or outlines.
- Shared interaction lives in game/core/interaction (Interactable, Pointer adapters; architecture.md §6). Only mouse, keyboard and gamepad adapters ship in e01.

## 4. Scope delta (ADDED)

- game/core/arrival/: lift sequence driven by `link.state` and the first `world.snapshot`; indicator digits advance only on real milestones (companion up, Ovis connected, model ready)
- game/core/interaction/: Interactable (hover, focus, activate), MousePointer, GamepadPointer, keyboard focus traversal across interactables in reading order
- Movement: first-person walk at 1.4 m/s with 0.25 s ease in/out, mouse look, gamepad sticks, no head bob, collision on a hand-authored navmesh; click on the floor or a desk to glide there along the navmesh (the meridian is the default path); `Tab` cycles 'go to' targets (desk, board, lift)
- Focus: activating a desk or the guest stool eases the camera over 0.6 s to the desk's focus_camera at 1.20 m seated eye height, ducks ambience by 6 dB, sends `focus.set`, and returns on `Esc` or walking away
- Feedback: hover warm rim (2700 K fresnel at 15%) and nameplate lift 4 mm; a soft click on activate; surface-aware footsteps (oak, travertine, rug)
- Settings card on the lift panel and on `Esc`: preset, FOV 70–100 (default 80), mouse sensitivity and invert, key remapping, gamepad, captions on/off and size, card text scale 100–200%, reduce motion, reduce flashes, terminal high-contrast theme, push-to-talk hold or toggle, master/ambience/voice volumes
- Board interaction: activating a board row 'calls' that agent to the Reading Room desk (e01s14 binder)

## 5. Dependencies and packages

- [OK] Godot built-in input, NavigationServer3D, Tween

## 6. Impact: dependents and test gaps

- Dependents: e01s18 cards and push-to-talk use the interaction layer, e01s20 accepts the experience.
- Test gaps: focus starting/stopping the terminal view, the arrival tracking real link milestones, and keyboard-only operation are covered by integration tests. Feel is agent-inspected.

## 7. Design

- Arrival is honest: the indicator reflects real milestones. With a healthy local fake host it takes about 2.5 s, and it never waits artificially beyond 1.2 s per floor.
- Movement favours comfort on a desktop monitor: no head bob, no camera roll, eased starts/stops, FOV default 80 with a slider.
- Wayfinding uses the room: the needs-you flag and warm lamp are visible from the lift, the meridian leads to the board, and the board names the agent. No HUD markers.
- Everything is operable with keyboard only, mouse only, or gamepad only.

Reason for Depth:
- Pointer adapters keep interactables input-agnostic, so cards, desks and the board need one implementation for every input (and, when the archived VR story resumes, for controllers).

## 8. Interfaces and data

- `Interactable` signals hovered/unhovered/activated/focused/unfocused
- `Session.focus(agent_key: String) -> void`

## 9. Quality bar

- Agent experience inspection at night from fixed wayfinding shots and the scripted arrival/approach clips: arrival, wayfinding from the lift, walk, sit, read, leave.

## 10. Performance budget

- Movement and focus paths hold the High preset budget (bench path 'arrival' and 'walk-to-desk').

## 11. Comfort, accessibility and privacy

- Comfort: no bob, no roll, eased motion, reduce motion removes the camera ease (cuts instead) and mascot celebrations shrink.
- Accessibility: remapping, captions, text scale, high-contrast terminal, colour-independent cues, one-handed operation by mouse.
- Privacy: the mic indicator and push-to-talk come from e01s18; settings never store tokens.

## 12. Failure modes

- Ovis unreachable: the lift stops between floors with 'Ovis unreachable, retrying', the doors still open, and the room shows the stale look.
- Navmesh can't reach the target: glide stops and the target pulses once.

## 13. Cross-platform

- Input via Godot actions only. No OS-specific input code.

## 14. Test strategy

Automated evidence:
- tools/godot-test.sh game/tests/interaction
- tools/integration.sh arrival
- tools/integration.sh keyboard-only
- tools/shots.sh wayfinding --preset high
- tools/motion-clip.sh arrival --world meridian

Manual acceptance:
- verify-script: agent experience inspection (wayfinding shots from the lift, arrival and approach clips, scripted keyboard-only and gamepad-only runs) written to review/approvals/e01s16-experience.yaml with evidence_kind agent-inspection; the 10 s wayfinding check is measured by the scripted first-time path that steers toward the most salient cue, not by a person.

## 15. Steps

1. Interaction layer with mouse, gamepad and keyboard traversal → verify: `tools/godot-test.sh game/tests/interaction`
2. Arrival sequence tied to link milestones → verify: `tools/integration.sh arrival`
3. Movement, glide-to-target and focus with terminal view start/stop → verify: `tools/integration.sh focus`
4. Settings card, remapping, captions, text scale, reduce motion and flashes → verify: `tools/godot-test.sh game/tests/settings`
5. Keyboard-only and gamepad-only scripted runs → verify: `tools/integration.sh keyboard-only`
6. Wayfinding shots and arrival clip, then agent experience inspection record → verify: `tools/review-check.sh review/approvals/e01s16-experience.yaml`

## 16. Out of scope

- VR locomotion and controller adapters (archived e01s21).
- A minimap or HUD (deliberately absent).

## 17. Acceptance criteria

- **AC1.** The lift indicator advances only on real milestones (asserted against the fake host timeline) and shows 'Ovis unreachable, retrying' when the host is down.
- **AC2.** Focusing a desk eases to 1.20 m seated eye height in 0.6 s (cut with reduce motion), ducks ambience 6 dB and sends one `focus.set`. Leaving sends `focus.set null`.
- **AC3.** Every interaction in the slice is reachable keyboard-only and gamepad-only in scripted runs.
- **AC4.** Settings persist across restarts, and reduce motion and reduce flashes visibly apply (test asserts camera cut and no lightning).
- **AC5.** The wayfinding shot from the lift shows the blocked desk's raised flag and warm lamp, approved in the experience review.
- **AC6.** The agent experience record exists at night, and the scripted salience path reaches the blocked desk within 10 s.

## 18. Verification Script (Step-by-Step)

1. Run `tools/integration.sh arrival`, `tools/integration.sh focus` and `tools/integration.sh keyboard-only`.
2. verify-script: render the wayfinding shots and clips at 23:00, inspect them and the scripted runs, and write review/approvals/e01s16-experience.yaml as an agent-inspection record.
3. Run `tools/review-check.sh review/approvals/e01s16-experience.yaml`.

## 19. Risks

- Glide and focus feel floaty or slow. Mitigation: tunable ease times reviewed in the motion clip before the experience review.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: desktop inputs only (mouse, keyboard, gamepad); no minimap or HUD by design
