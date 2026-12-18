# e01s13: The Sheep: purposeful animation, contact and gaze

## 1. Identity

- Story: e01s13 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P1 · BCPs: 7 · Depends on: e01s11, e01s12
- Tasks ledger: `e01s13-tasks.yaml` · Story verify: `tools/review-check.sh review/approvals/e01s13-sheep-motion.yaml`

## 2. User story

As Ricardo, I want the sheep to sit with weight, type on real keys, look at me when I approach, raise its flag when it needs me and celebrate briefly when it finishes, so it feels alive but never performs fake work.

## 3. Context

- vision.md behaviours per state: working (typing intensity from real byte rate, thinking pose without output), blocked (turn, flag, one wave per approach, patient look), done-unseen (one celebration then coffee), idle (coffee, stretch, glance at rain), unknown/offline (still, lamp low).
- Godot 4.8 class pages exist for TwoBoneIK3D and LookAtModifier3D (SkeletonModifier3D family).

## 4. Scope delta (ADDED)

- Animation library (Blender actions exported to GLB): sit idle with breathing and weight shifts, type loop (three intensities), thinking pose, coffee sip, stretch, glance, flag raise, wave, patient look, celebration (paper plane), nod, listen (ears perk), speak idle
- game/characters/sheep/sheep_brain.gd: AnimationTree state machine with blend spaces; inputs only from a `MascotState` resource (state, intensity, user_distance, user_position, speaking_envelope, cursor_row)
- IK: TwoBoneIK3D for hooves on keys and mug; LookAtModifier3D for head and eyes with the eyes leading the head by 120 ms; seat compression via a shape key
- Blink model (log-normal intervals, more blinks after speech), micro-saccades on the terminal while working
- Motion clips: `approach-blocked`, `working-typing`, `done-celebration`, `idle-coffee`, `listening`, `offline`

## 5. Dependencies and packages

- [OK] Godot built-in SkeletonModifier3D nodes

## 6. Impact: dependents and test gaps

- Dependents: e01s14 feeds MascotState from real data, and e01s19 feeds speaking_envelope.
- Test gap: state-machine transitions are testable headless with synthetic MascotState sequences, while feel is agent-inspected via clips.

## 7. Design

- The brain never invents states: every transition comes from MascotState. Idle variations (coffee, stretch, glance) only play in the idle state.
- Wave rule: one wave per approach into 4 m. Re-arms after the user leaves 6 m or 60 s passes.
- Gaze priority: user within 2.5 m > speaking > cursor row while working > ambient glance.
- Contact: IK targets are sockets on the desk (keyboard rows, mug handle, stool seat), so hooves don't float or intersect.

Reason for Depth:
- MascotState decouples animation from Ovis, so the same brain runs from fixtures in clips and from live data in the room.

## 8. Interfaces and data

- `MascotState {state: StringName, intensity: float, user_distance: float, user_position: Vector3, speaking_envelope: float, cursor_row: int}`

## 9. Quality bar

- Agent motion inspection approves each clip: weight, contact without sliding or intersection, natural gaze timing, restraint (no loops of attention-seeking).

## 10. Performance budget

- Animation update ≤ 0.3 ms CPU per mascot at full detail (measured).

## 11. Comfort, accessibility and privacy

- Reduce motion lowers celebration amplitude and disables the paper plane flight.

## 12. Failure modes

- IK target unreachable: blends back to the authored pose rather than stretching.

## 13. Cross-platform

- Engine-only.

## 14. Test strategy

Automated evidence:
- tools/godot-test.sh game/tests/characters/sheep_brain
- tools/motion-clip.sh sheep-all --preset high

Manual acceptance:
- verify-script: agent motion inspection of the six clips in review/approvals/e01s13-sheep-motion.yaml (kind motion).

## 15. Steps

1. Author and export the animation library → verify: `tools/godot-test.sh game/tests/characters/sheep_anims`
2. AnimationTree brain driven only by MascotState, with transition tests → verify: `tools/godot-test.sh game/tests/characters/sheep_brain`
3. IK contact on keys, mug and stool; gaze with eye lead → verify: `tools/godot-test.sh game/tests/characters/sheep_ik`
4. Blinks, saccades and reduce motion → verify: `tools/godot-test.sh game/tests/characters/sheep_face`
5. Motion clips and agent inspection record → verify: `tools/review-check.sh review/approvals/e01s13-sheep-motion.yaml`

## 16. Out of scope

- Locomotion around the room (mascots stay at their desks in e01).

## 17. Acceptance criteria

- **AC1.** Every animation state is reachable only via a MascotState input, and tests assert no state plays without its input.
- **AC2.** Typing plays only for state working with intensity > 0. With intensity 0 the thinking pose plays.
- **AC3.** Blocked gives exactly one wave per approach, re-armed after leaving 6 m or 60 s.
- **AC4.** Eyes lead the head by 120 ms ± 20 ms in the gaze test.
- **AC5.** Hooves stay within 5 mm of IK targets during the typing and mug clips (measured in test).
- **AC6.** All six motion clips are approved by agent motion inspection with matching hashes.

## 18. Verification Script (Step-by-Step)

1. Run `tools/motion-clip.sh sheep-all --preset high`.
2. verify-script: watch each clip and write review/approvals/e01s13-sheep-motion.yaml. as an agent-inspection record
3. Run `tools/review-check.sh review/approvals/e01s13-sheep-motion.yaml`.

## 19. Risks

- SkeletonModifier3D behaviour changed across 4.x versions. Mitigation: the IK step tests the nodes in 4.8 before authoring depends on them, with a scripted fallback via Skeleton3D pose overrides.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: mascots stay seated at their desks; no walking in e01
