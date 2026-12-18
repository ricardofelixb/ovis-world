# e01s12: The Sheep: model, rig and materials

## 1. Identity

- Story: e01s12 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P1 · BCPs: 6 · Depends on: e01s08
- Tasks ledger: `e01s12-tasks.yaml` · Story verify: `tools/review-check.sh review/approvals/e01s12-sheep-model.yaml`

## 2. User story

As Ricardo, I want the Pixel Office sheep reborn as a beautifully made 3D character, recognisably the same species with its colours and badge, built to emote with weight and gaze, so my agent feels present.

## 3. Context

- Fork reference: apps/web/src/fork/office/Pet.tsx SPECIES sheep #F1E7D3 body, face #4A3B33, badge #E8744F, the fallback species (Pi agents and unknowns).
- vision.md style: designer vinyl meets felt, about 0.85 m tall seated, 1 : 1.6 head-to-body, cream bouclé fleece with sculpted curl normals and a fuzz rim shader (no hair system), walnut-brown face, coral enamel badge on a knit lanyard, felt hooves, glossy eyes with lids and catchlights, perking ears.

## 4. Scope delta (ADDED)

- art/characters/sheep/sheep.blend: sculpt-based base mesh with clean quad topology for deformation, LOD0/LOD1/LOD2, UVs, texture set (base colour, normal, ORM, fuzz mask)
- Rig: deform skeleton (spine 4, neck 2, head, jaw, ears 2×2, eyelids, eyes for LookAt, arms with hooves 2×4 incl. a finger-like hoof split for keys and mug, legs, a fleece jiggle chain) ≤ 90 bones; 52 ARKit-style blend shapes adapted to the face (visemes, brows, blink, smile), exported via the pipeline
- game/characters/sheep/sheep.tscn with Skeleton3D, eye shader (wet cornea, catchlight), fleece shader (fuzz rim, curl normal detail), badge and lanyard
- Shot suite `sheep-turntable` (front, three-quarter, profile, back, face macro, hoof macro, at night lamp light and day) and an expression sheet of neutral/happy/patient/listening/thinking

## 5. Dependencies and packages

- [OK] Original work, no third-party character assets

## 6. Impact: dependents and test gaps

- Dependents: e01s13 (animation), e01s14 (mood/state), e01s19 (visemes).
- Test gap: rig correctness (bones, shape keys, names) is testable, while appeal is agent-inspected.

## 7. Design

- Recognisability test: at 10 m the silhouette and cream/coral colours must read as the Pixel Office sheep. The turntable includes a distance shot.
- Shape keys use the ARKit 52 naming so later species and any lip-sync tooling share one face vocabulary.
- Eyes are separate meshes with LookAt targets, so gaze is procedural (e01s13).
- game/characters/cast is an independent kit outside this plan. If it already holds a sheep, this story verifies it against the rig contract, budgets and checklist and adapts it rather than remodelling; otherwise it builds the sheep under game/characters/sheep as planned. Either way the rig contract and tests here are the gate.

Reason for Depth:
- A shared face vocabulary (52 named shapes) across species avoids per-species animation code in e02.

## 8. Interfaces and data

- Bone names: `DEF-spine.*`, `DEF-head`, `DEF-jaw`, `DEF-eye.L/R`, `DEF-ear.L/R.*`, `DEF-hand.L/R`, `DEF-hoof_*.L/R`
- Blend shapes: ARKit names (e.g. jawOpen, eyeBlinkLeft, mouthSmileLeft) plus `viseme_*`

## 9. Quality bar

- Agent art inspection approves the turntable and expression sheet, including deformation checks at extreme poses (arms up, head turned 70°, seated).

## 10. Performance budget

- ≤ 60k triangles LOD0, ≤ 90 bones, ≤ 52 shape keys plus visemes, ≤ 3 materials, textures ≤ 4K (face/eyes 2K).

## 11. Comfort, accessibility and privacy

- Expressions avoid uncanny realism: stylised, readable from distance.

## 12. Failure modes

- Fleece shader looks noisy in motion: tested in the motion clip of e01s13.

## 13. Cross-platform

- Standard skinning and blend shapes.

## 14. Test strategy

Automated evidence:
- tools/godot-test.sh game/tests/characters/sheep_rig
- tools/assets-check.sh
- tools/shots.sh sheep-turntable --preset high

Manual acceptance:
- verify-script: agent art inspection of the turntable, expression sheet and deformation poses in review/approvals/e01s12-sheep-model.yaml.

## 15. Steps

1. Concept turnaround and silhouette check at distance (approved before modelling) → verify: `tools/review-check.sh review/approvals/e01s12-sheep-concept.yaml`
2. Model, topology and LODs exported within budget → verify: `tools/assets-check.sh`
3. Rig, skin weights and shape keys with naming tests → verify: `tools/godot-test.sh game/tests/characters/sheep_rig`
4. Fleece, eye and badge materials, turntable and expression sheet → verify: `tools/shots.sh sheep-turntable --preset high`
5. Agent art inspection → verify: `tools/review-check.sh review/approvals/e01s12-sheep-model.yaml`

## 16. Out of scope

- Other species (roadmap e02).

## 17. Acceptance criteria

- **AC1.** A concept inspection record exists before final modelling.
- **AC2.** The rig test confirms bone names, ≤ 90 bones, the 52 ARKit names plus visemes, and that every skinned vertex has weights summing to 1.
- **AC3.** The sheep passes budgets and provenance (original work).
- **AC4.** The turntable, expression sheet and extreme-pose deformation shots are approved by agent art inspection with matching hashes.
- **AC5.** The distance shot reads as the Pixel Office sheep (checked in the review).

## 18. Verification Script (Step-by-Step)

1. Render the turntable suite and open the sheet.
2. verify-script: the implementing agent inspects the full-resolution evidence against the story checklist and writes the record (reviewer: agent id and model, reviewer_kind: agent, evidence_kind: agent-inspection) in review/approvals/e01s12-sheep-model.yaml.
3. Run `tools/review-check.sh review/approvals/e01s12-sheep-model.yaml`.

## 19. Risks

- Character art is the hardest quality bar. Mitigation: the concept gate first, then a face-only pass before the body.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: one species; the fleece uses shading, not strands
