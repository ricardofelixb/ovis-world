# e01s06: Fixed-view in-engine screenshots, baselines and hash-bound agent review records

## 1. Identity

- Story: e01s06 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P1 · BCPs: 5 · Depends on: e01s05
- Tasks ledger: `e01s06-tasks.yaml` · Story verify: `tools/check.sh review`

## 2. User story

As Ricardo, I want every look of Meridian rendered from the same cameras, at the same time and weather, every time, and judged by an agent whose inspection record is tied to the exact images and honestly labelled, so quality is visible early, never drifts unnoticed, and never waits on me.

## 3. Context

- Godot CLI: --write-movie <file>.png forces fixed fps and deterministic frames, with --fixed-fps, --quit-after and --resolution. Unknown args are ignored, so user args go after `--` and are read with OS.get_cmdline_user_args().
- magick is on the machine for diffs. Gray box shots must never pass art review (scope constraint).

## 4. Scope delta (ADDED)

- game/core/shots/shot_runner.gd: loads a world, sets time/weather/preset/scenario fixture, frames each `shot_*` camera, warms up N frames, writes PNGs
- review/shots.yaml: shot suites (night, day, dusk, rain, close-ups, legibility) with camera, time, weather, preset, resolution and fixture
- tools/shots.sh <suite> [--preset P]: renders to review/out/<suite>/, then tools/shot-diff.sh compares against review/baselines/ (LFS) with a per-shot RMSE threshold and writes a contact sheet
- tools/motion-clip.sh <clip>: deterministic movie capture of scripted camera paths (arrival, approach, reactions) to review/out/motion/*.mp4 via ffmpeg
- review/approvals/*.yaml schema: reviewer (agent id + model), reviewer_kind (agent | human), evidence_kind (agent-inspection | automated | local-live-test), kind (art | motion | audio | legibility | experience), suite, verdict (approved | changes), checklist results, notes, sha256 per evidence file, `graybox: false` attestation; and tools/review-check.sh validating that every listed file exists and hashes match

## 5. Dependencies and packages

- [OK] ImageMagick (present), ffmpeg (present), used by tools only, not shipped

## 6. Impact: dependents and test gaps

- Dependents: every art story (e01s09–e01s13) and e01s20 use these suites and approvals.
- Test gap: none yet. This story's own tests prove determinism (two runs give identical images within threshold).

## 7. Design

- Determinism: fixed fps, fixed time-of-day value, weather seed, scenario fixture instead of live data, 30 warm-up frames for TAA-free stable output.
- A review record approves specific sha256s. Changing a baseline invalidates its approval until re-reviewed.
- `graybox: true` shots can exist for harness tests but review-check rejects approvals of kind art/experience whose evidence is tagged graybox.
- Honest labels: agents write only reviewer_kind agent with their own id. review-check rejects an agent record whose reviewer names Ricardo or claims to be human, and no story requires a reviewer_kind human record. Ricardo's own review is optional after delivery and never a gate.
- Agent inspection means reading the full-resolution PNGs and contact sheets (and frame strips for clips) against the story's checklist, plus the automated metrics; the record says what was inspected and what wasn't.

Reason for Depth:
- Hash-bound, honestly labelled review records make agent inspection auditable by tools, so a story can't be closed with stale, missing or misattributed review.

## 8. Interfaces and data

- `tools/shots.sh <suite> [--preset low|medium|high|ultra] [--world meridian|testbench]`
- `tools/review-check.sh <approval.yaml>`: exit 0 only for an approved verdict with matching hashes and non-graybox evidence for art kinds

## 9. Quality bar

- Contact sheets label each image with suite, camera, time, weather, preset and commit.

## 10. Performance budget

- The full night suite renders in under 3 minutes on the RTX 4090.

## 11. Comfort, accessibility and privacy

- Shots use scenario fixtures only. No live terminal content enters review files.

## 12. Failure modes

- Non-deterministic shots (particles, unseeded noise) fail the determinism test with the offending shot named.

## 13. Cross-platform

- Shot runner is engine-side GDScript, and the diff tooling is Linux-first.

## 14. Test strategy

Automated evidence:
- tools/godot-test.sh game/tests/shots
- tools/shots.sh harness --world testbench (determinism check: two renders within RMSE 0.002)
- bun test --cwd tools/review test

Manual acceptance:
- none in this story (it creates the review mechanism)

## 15. Steps

1. Shot runner with deterministic settings and fixtures → verify: `tools/godot-test.sh game/tests/shots`
2. Shot suites file and tools/shots.sh with the testbench harness suite → verify: `tools/shots.sh harness --world testbench`
3. Diff and contact sheet against baselines → verify: `tools/shot-diff.sh harness`
4. Approval schema and tools/review-check.sh with graybox rejection → verify: `tools/check.sh review`
5. Motion clip capture → verify: `tools/motion-clip.sh harness-orbit --world testbench`

## 16. Out of scope

- Actual art approvals (made in the art stories).

## 17. Acceptance criteria

- **AC1.** Rendering the harness suite twice produces images within RMSE 0.002 of each other.
- **AC2.** Each suite entry fixes camera, time, weather, preset, resolution and fixture, and the contact sheet labels them.
- **AC3.** Motion clips render deterministically at a fixed fps to mp4.
- **AC4.** `tools/review-check.sh` fails when a hash mismatches, a file is missing, the verdict is `changes`, an art/experience record cites graybox evidence, or an agent record names Ricardo as reviewer or claims reviewer_kind human.
- **AC5.** No story's verify requires a reviewer_kind human record.

## 18. Verification Script (Step-by-Step)

1. Run `tools/check.sh review` and confirm exit 0.
2. Edit one byte of an approved PNG copy and confirm review-check fails.

## 19. Risks

- Subtle GPU driver nondeterminism. Mitigation: RMSE threshold rather than exact bytes, and the driver version recorded in the contact sheet.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: baselines are produced on the RTX 4090 Linux machine only; other GPUs get their own baselines later
