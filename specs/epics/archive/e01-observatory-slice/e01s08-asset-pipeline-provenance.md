# e01s08: Blender to GLB pipeline, asset budgets, LFS and provenance

## 1. Identity

- Story: e01s08 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P1 · BCPs: 5 · Depends on: e01s01
- Tasks ledger: `e01s08-tasks.yaml` · Story verify: `tools/check.sh assets`

## 2. User story

As Ricardo, I want every model exported the same way from Blender, every asset inside a budget, and every third-party file traceable to a licence, so the world stays beautiful, fast and legally clean.

## 3. Context

- Constraint: Blender Python to GLB, Git LFS, free appropriately licensed assets with provenance, no purchases. Downloads happen during implementation, not planning.
- Sources: Poly Haven and ambientCG (CC0) textures/HDRIs, Freesound CC0 sounds, JetBrains Mono and Inter (OFL 1.1).
- Independent art kits in game/decor/finishes, game/decor/botany and game/characters/cast are produced by parallel jobs outside this plan. This pipeline's budgets and provenance gate apply to whatever of them the slice places.

## 4. Scope delta (ADDED)

- art/pipeline/export_glb.py (Blender --background --python): applies transforms, validates names (`SM_`, `SK_`, `COL_`, `LOD1`), triangulation off, exports GLB with tangents, writes a sidecar .json (tris, materials, texture sizes, bones, shape keys)
- art/pipeline/lightmap_uv.py: checks a non-overlapping UV2 with texel density targets for static meshes
- art/budgets.yaml: per-asset-class budgets (hero desk props, mascot, architecture modules, city cards) for triangles, materials, texture resolution, bones and blend shapes
- assets/PROVENANCE.yaml: every third-party file with source URL, author, licence (CC0/OFL/MIT/CC-BY with attribution text), retrieval date and sha256. tools/assets-check.sh enforces presence, hashes and allowed licences
- tools/export-all.sh: re-exports every .blend in art/ and fails if any GLB differs from the committed one (determinism)

## 5. Dependencies and packages

- [OK] Blender 5.3 (Arch), version pinned in art/pipeline/blender.version
- [OK] Poly Haven / ambientCG CC0, Freesound CC0, Google Fonts OFL

## 6. Impact: dependents and test gaps

- Dependents: all art stories e01s09–e01s13 and the sound story e01s17 (audio provenance).
- Test gap: licence drift. assets-check rejects any file under assets/ or art/ without a provenance entry or with a non-allowed licence (CC-BY-NC, CC-BY-SA, unknown).

## 7. Design

- Original work dominates. Third-party material is limited to textures, HDRIs, fonts and sounds. Meshes and the mascot are made for Ovis World.
- Allowed licences: CC0, OFL-1.1, MIT, CC-BY-4.0 (with attribution kept in assets/ATTRIBUTION.md). Everything else is refused.
- GLBs are imported by Godot with import presets kept in `.import` files, and the material setup is in Godot (.tres) so it can be tuned without re-exporting.

Reason for Depth:
- Sidecar stats let the budget check run without opening Godot, keeping the asset gate fast.

## 8. Interfaces and data

- `blender --background art/x.blend --python art/pipeline/export_glb.py -- --out assets/x.glb`
- `tools/assets-check.sh` exit 0/1

## 9. Quality bar

- Every exported mesh has correct scale (1 unit = 1 m), +Y up in Godot, and a named collision mesh where interaction needs it.

## 10. Performance budget

- Budgets are set so the High preset target is reachable: the hero desk set ≤ 120k triangles, the Sheep ≤ 60k triangles at LOD0 with ≤ 90 bones and ≤ 52 shape keys, architecture modules ≤ 400k triangles total for the slice footprint, textures ≤ 4K for hero surfaces and ≤ 2K otherwise.

## 11. Comfort, accessibility and privacy

- Provenance lists no personal data.

## 12. Failure modes

- Blender version mismatch: export refuses to run.
- A texture above budget: assets-check names the file and its size.

## 13. Cross-platform

- GLB and PNG/EXR sources are portable, and texture compression is set per platform in import settings (e01s07).

## 14. Test strategy

Automated evidence:
- tools/check.sh assets
- tools/export-all.sh --check (on the sample asset)

Manual acceptance:
- none

## 15. Steps

1. Blender export script with naming validation and stats sidecar on a sample asset → verify: `tools/export-all.sh --check`
2. Lightmap UV2 validation → verify: `blender --background art/samples/sample_desk.blend --python art/pipeline/lightmap_uv.py -- --check`
3. Budgets and budget check from sidecars → verify: `tools/assets-check.sh --budgets`
4. Provenance file and licence gate → verify: `tools/assets-check.sh --provenance`

## 16. Out of scope

- The art itself (e01s09–e01s13).

## 17. Acceptance criteria

- **AC1.** Exporting the sample .blend twice produces byte-identical GLBs and sidecars.
- **AC2.** A mesh missing UV2 or with overlapping UV2 fails the lightmap check.
- **AC3.** An asset over budget fails `tools/assets-check.sh --budgets` with the asset and metric named.
- **AC4.** A third-party file without a provenance entry, with a hash mismatch, or with a non-allowed licence fails the provenance gate.
- **AC5.** All binaries are tracked by LFS according to .gitattributes.
- **AC6.** `tools/assets-check.sh` covers files under game/decor/ and game/characters/ that the slice references, without requiring those kits to exist.

## 18. Verification Script (Step-by-Step)

1. Run `tools/check.sh assets` and confirm exit 0.
2. Add an unlisted PNG under assets/ and confirm the gate fails.

## 19. Risks

- Blender GLB exporter output varies with add-on versions. Mitigation: pinned Blender version and the determinism check.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: no automated aesthetic judgement; art quality is judged by agent inspection in each art story; Ricardo may review later, never as a gate
