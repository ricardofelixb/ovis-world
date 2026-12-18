# e01s11: The Reading Room hero desk

## 1. Identity

- Story: e01s11 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P1 · BCPs: 5 · Depends on: e01s09
- Tasks ledger: `e01s11-tasks.yaml` · Story verify: `tools/review-check.sh review/approvals/e01s11-desk-closeups.yaml`

## 2. User story

As Ricardo, I want one desk so well made that I believe it at arm's length, with a monitor I can read and cues that tell me its agent's state, so the first desk sets the standard for every desk after it.

## 3. Context

- vision.md materials: solid walnut top, blackened steel legs, leather blotter, brass task lamp, ceramic mug, linen notebook, guest stool at 0.65 m, desk at 0.74 m.
- Desk cues needed by e01s14: lamp (attention warmth), brass flag (needs you), nameplate with status dot, monitor surface for the live terminal, keyboard for real-activity foley.

## 4. Scope delta (ADDED)

- art/meridian/desk/*.blend: walnut desk, steel legs, leather blotter, monitor on a brass arm, mechanical keyboard with individual keycaps, brass task lamp with a fabric shade, brass flag on a pivot, walnut nameplate with an inset status dot, mug, notebook, guest stool, mascot stool
- game/worlds/meridian/desk/hero_desk.tscn with named sockets: monitor_surface, lamp, flag, nameplate, keyboard, mug, seat_mascot, seat_guest, focus_camera
- Shot suite `desk-closeups` (night and day: three-quarter, guest-stool eye height 1.20 m looking at the monitor, lamp and mug macro, keyboard macro, flag raised, nameplate)

## 5. Dependencies and packages

- [OK] ambientCG CC0 wood/leather/metal bases, re-authored, listed in provenance

## 6. Impact: dependents and test gaps

- Dependents: e01s13 (contact targets on keyboard, mug, stool), e01s14 (cue sockets), e01s15 (monitor_surface UVs and physical size).
- Test gap: socket presence and the monitor's physical size are testable, while the look is agent-inspected.

## 7. Design

- Monitor: 27-inch equivalent 16:9 panel with an emissive SubViewport surface (the terminal from e01s15) under a slightly rough glass clearcoat, with a reflection probe tuned so the glass never washes out text.
- Flag and lamp are separate meshes with pivots, animated by e01s14 rather than baked.
- Desk is a static lightmapped object, while moving parts (flag, lamp head, mug) are dynamic and probe-lit.
- Finishes and plants may come from the independent kits (game/decor/finishes, game/decor/botany) when present and within budget. The story still owns the composition and the final shots, and doesn't wait for them.

Reason for Depth:
- Named sockets keep e01s14/e01s15 independent of the desk's mesh layout, which e02 reuses for every desk.

## 8. Interfaces and data

- HeroDesk sockets listed above (GDScript constants)
- `HeroDesk.monitor_surface: MeshInstance3D` with a 0.597 × 0.336 m active area

## 9. Quality bar

- Agent art inspection approves the desk-closeups suite at High 2560x1440, night and day.
- Close-up checklist: no texture stretching at the guest-stool view, believable wood grain direction, correct contact shadows under the mug, keyboard and lamp.

## 10. Performance budget

- Desk set ≤ 120k triangles at LOD0 with LOD1/LOD2, and a desk-focus camera path p99 ≤ 16.7 ms.

## 11. Comfort, accessibility and privacy

- Status dot colour is never the only cue (flag + lamp + nameplate text).

## 12. Failure modes

- Monitor glare hides text: probe intensity and clearcoat roughness are tuned against the legibility suite (e01s15).

## 13. Cross-platform

- Standard materials only.

## 14. Test strategy

Automated evidence:
- tools/godot-test.sh game/tests/desk (sockets and monitor size)
- tools/assets-check.sh
- tools/shots.sh desk-closeups --preset high

Manual acceptance:
- verify-script: agent art inspection of desk-closeups in review/approvals/e01s11-desk-closeups.yaml.

## 15. Steps

1. Model, UV2 and export the desk set within budget → verify: `tools/assets-check.sh`
2. Assemble hero_desk.tscn with sockets and the monitor surface → verify: `tools/godot-test.sh game/tests/desk`
3. Materials, lighting integration and probes, then the close-up suite → verify: `tools/shots.sh desk-closeups --preset high`
4. Agent art inspection → verify: `tools/review-check.sh review/approvals/e01s11-desk-closeups.yaml`

## 16. Out of scope

- Desk variations for other species (roadmap e02).

## 17. Acceptance criteria

- **AC1.** The desk scene exposes every named socket, and the monitor active area is 0.597 × 0.336 m.
- **AC2.** The desk set passes budgets (≤ 120k triangles LOD0 with LODs) and provenance.
- **AC3.** The desk-closeups suite at night and day is approved by agent art inspection with matching hashes, including the close-up checklist.
- **AC4.** The desk-focus path meets p99 ≤ 16.7 ms at High 2560x1440.

## 18. Verification Script (Step-by-Step)

1. Render `tools/shots.sh desk-closeups --preset high`.
2. verify-script: the implementing agent inspects the full-resolution evidence against the story checklist and writes the record (reviewer: agent id and model, reviewer_kind: agent, evidence_kind: agent-inspection) in review/approvals/e01s11-desk-closeups.yaml.
3. Run `tools/review-check.sh review/approvals/e01s11-desk-closeups.yaml`.

## 19. Risks

- Monitor reflection fights legibility. Mitigation: the legibility suite in e01s15 can request probe changes here.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: one desk design in e01; species-specific desk props come with the cast in e02
