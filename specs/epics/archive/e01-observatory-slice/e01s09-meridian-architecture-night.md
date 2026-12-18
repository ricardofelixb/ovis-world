# e01s09: Meridian architecture, materials and night lookdev for the slice footprint

## 1. Identity

- Story: e01s09 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P1 · BCPs: 7 · Depends on: e01s06, e01s07, e01s08
- Tasks ledger: `e01s09-tasks.yaml` · Story verify: `tools/review-check.sh review/approvals/e01s09-night-architecture.yaml`

## 2. User story

As Ricardo stepping out of the lift at 11 PM, I want Meridian to look like high-end architectural visualisation, calm, crafted and unmistakably its own, so the place is worth returning to.

## 3. Context

- vision.md defines Meridian: floor 41, 24 × 14 m, 4.2 m ceiling, oculus, meridian line, Reading Room bay, materials table and night palette.
- The e01 footprint: lift lobby, operations board under the oculus, Reading Room bay, server niche at final quality. The rest of the floor sits dark behind smoked glass as an intentional pause.

## 4. Scope delta (ADDED)

- art/meridian/*.blend architecture modules (shell, glazing with bronze mullions, coffered board-formed concrete ceiling, oculus, felt panels, walnut lift with travertine threshold, smoked oak floor with brass inlay, server niche, operations board housing)
- game/worlds/meridian/meridian.tscn implementing WorldContract, materials (.tres), LightmapGI night bake (directional lightmaps), ReflectionProbes (lobby, board, Reading Room, glass), WorldEnvironment night (AgX, auto-exposure off, EV fixed per shot), volumetric haze at High+
- review/shots.yaml suites `night-architecture` (8 shots: lift doors open, down the meridian, oculus up, board, Reading Room wide, niche, glass reflection detail, brass inlay close-up)

## 5. Dependencies and packages

- [OK] Poly Haven / ambientCG CC0 textures as bases only, re-authored and listed in provenance

## 6. Impact: dependents and test gaps

- Dependents: e01s10 (city behind the glass), e01s11 (desk in the bay), e01s16 (arrival), e01s17 (sound zones).
- Test gap: art quality isn't automatable. The suite's agent inspection record is the gate, plus perf and budget gates.

## 7. Design

- Lighting: baked LightmapGI for the static night set (lamps and pendants as static omni/spot lights, city glow via emissive cards and the sky) with directional lightmaps for normal-mapped specular. Dynamic objects (mascot, door) receive LightmapProbes.
- Reflections: box-projected ReflectionProbes per zone, SSR at High+ for the oak and glass only, glass reflectance 2–4%.
- Night exposure fixed per shot (EV around 3–5) so reviews compare like with like.
- Finishes and plants may come from the independent kits (game/decor/finishes, game/decor/botany) when present and within budget. The story still owns the composition and the final shots, and doesn't wait for them.

Reason for Depth:
- Modules instead of one monolithic mesh, so lightmap texel density and LODs can be tuned per surface.

## 8. Interfaces and data

- WorldContract anchors present: arrival, desk_slot_reading_room, board, rack, sound_zone_lobby/_board/_reading/_niche, shot_* cameras

## 9. Quality bar

- Agent art inspection approves all 8 night shots at High 2560x1440 with sha256-bound records.
- No visible lightmap seams, light leaks, z-fighting or stretched textures in any shot (reviewer checklist in the approval).

## 10. Performance budget

- High 2560x1440 arrival path p99 ≤ 16.7 ms (hard), p95 reported against 8.33 ms.
- Budgets from art/budgets.yaml pass.

## 11. Comfort, accessibility and privacy

- No flashing lights in architecture.

## 12. Failure modes

- Lightmap bake differences between runs. Mitigation: commit the .lmbake via LFS and rebake only on purpose.

## 13. Cross-platform

- Materials use standard BaseMaterial3D/ShaderMaterial features available on Forward+ across Vulkan, D3D12 and Metal.

## 14. Test strategy

Automated evidence:
- tools/godot-test.sh game/tests/worlds (Meridian passes the contract)
- tools/assets-check.sh
- tools/shots.sh night-architecture --preset high
- tools/perf.sh --preset high --res 2560x1440 --path arrival

Manual acceptance:
- verify-script: agent art inspection of the night-architecture suite recorded in review/approvals/e01s09-night-architecture.yaml (kind art, graybox false).

## 15. Steps

1. Block the slice footprint at true scale and pass the world contract (blocking is not reviewable) → verify: `tools/godot-test.sh game/tests/worlds`
2. Model, UV2 and export the architecture modules within budget → verify: `tools/assets-check.sh`
3. Materials, night lighting, LightmapGI bake and reflection probes → verify: `tools/shots.sh night-architecture --preset high`
4. Performance pass on the arrival path → verify: `tools/perf.sh --preset high --res 2560x1440 --path arrival`
5. Agent art inspection and approval record → verify: `tools/review-check.sh review/approvals/e01s09-night-architecture.yaml`

## 16. Out of scope

- Day/dusk lighting and weather (e01s10).
- The rest of the floor beyond the footprint (roadmap e02).

## 17. Acceptance criteria

- **AC1.** Meridian passes the world contract with every anchor present.
- **AC2.** All architecture assets pass budgets and provenance.
- **AC3.** The 8-shot night suite renders deterministically at High 2560x1440 and is approved by agent art inspection, with hashes matching.
- **AC4.** The arrival path at High 2560x1440 meets p99 ≤ 16.7 ms, and its p95 is recorded.
- **AC5.** The review checklist confirms no light leaks, seams, z-fighting or stretched textures.

## 18. Verification Script (Step-by-Step)

1. Run `tools/shots.sh night-architecture --preset high` and open the contact sheet.
2. verify-script: The implementing agent inspects the full-resolution evidence against the story checklist and writes the record (reviewer: agent id and model, reviewer_kind: agent, evidence_kind: agent-inspection).
3. Run `tools/review-check.sh review/approvals/e01s09-night-architecture.yaml`.

## 19. Risks

- Arch-viz quality needs many iterations. Mitigation: the review loop starts with one hero shot (down the meridian) before modelling the rest.
- Baked lighting time on large lightmaps. Mitigation: texel density per module and bake at Medium quality during iteration.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: only the slice footprint is at final quality; the rest of the floor is a deliberate dark architectural pause
