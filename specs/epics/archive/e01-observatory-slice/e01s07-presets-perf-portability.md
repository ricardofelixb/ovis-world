# e01s07: Desktop graphics presets, frame-timing benchmark and portability checks

## 1. Identity

- Story: e01s07 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P1 · BCPs: 6 · Depends on: e01s05
- Tasks ledger: `e01s07-tasks.yaml` · Story verify: `tools/check.sh perf-portability`

## 2. User story

As Ricardo, I want measured frame timing on my RTX 4090 and i9-14900KF at fixed resolutions, adjustable graphics presets, and automatic checks that keep the project portable to Windows and macOS, so 120 FPS is evidence, not hope.

## 3. Context

- Goal: 120 FPS desktop (p95 frame time ≤ 8.33 ms) at the High preset, measured, never assumed.
- Ricardo's cross-platform update: isolate OS code, avoid Linux-only IPC and Vulkan-only assets, adjustable presets, practical portability checks. Packaging and hardware validation on Windows/macOS are later (roadmap e05).
- Godot 4.8 has Vulkan↔D3D12 fallback, Metal on macOS, and Compatibility as a last resort. VR (Mobile renderer, 90 FPS delivered) is archived with e01s21 and isn't measured here.

## 4. Scope delta (ADDED)

- game/core/settings/presets.gd: Low, Medium, High, Ultra (MSAA 2x/4x/4x/8x, shadow atlas sizes, SSAO/SSIL/SSR on at High+, volumetric fog density, render scale 0.77/1.0/1.0/1.0 with FSR2 only at Low, glow) plus user overrides; persisted in user://settings.cfg
- game/core/perf/bench.gd and tools/perf.sh: fixed camera paths in Meridian (arrival, walk to the desk, focus the terminal, look at the city) at 1920x1080, 2560x1440 and 3840x2160, vsync off, writing per-frame CSV (cpu, gpu via RenderingServer timestamps, total) and a summary JSON with p50/p95/p99
- tools/portability-check.sh: export presets for Linux, Windows and macOS configured; ETC2/ASTC and S3TC/BPTC texture import enabled; no absolute paths or Linux path separators in res://; OS-specific code only under game/platform/ and companion/src/platform/; companion builds with `bun build --compile --target` for linux-x64, windows-x64 and darwin-arm64; the game runs headless with --rendering-driver d3d12 rejected gracefully on Linux
- docs/adr/0003-renderer.md: Forward+ for desktop with presets; Compatibility not supported for Meridian in e01

## 5. Dependencies and packages

- [OK] Godot export templates 4.8-stable (pinned in e01s01)
- [OK] bun build --compile cross targets (no extra packages)

## 6. Impact: dependents and test gaps

- Dependents: e01s09–e01s17 must hold the High preset budget, and e01s20 uses the bench for acceptance.
- Test gap: perf numbers are machine-specific, so the bench records the GPU, driver, CPU, kernel and resolution in every summary.

## 7. Design

- Bench runs the same scripted paths every time with a scenario fixture, and the summary JSON is compared against review/perf/budgets.yaml (High @2560x1440 p95 ≤ 8.33 ms goal, any preset p99 ≤ 16.7 ms hard gate).
- A failing goal is reported, not hidden. The goal gate becomes binding in e01s20 when content is complete.
- Portability checks are static and build-level, so they run on Linux without Windows or macOS hardware.

Reason for Depth:
- Presets as data, not code paths, so new hardware gets a preset row, not a branch.

## 8. Interfaces and data

- `tools/perf.sh --preset high --res 2560x1440 --path arrival` writes review/perf/out/<stamp>/summary.json
- `tools/portability-check.sh` exit 0/1 with each failed rule named

## 9. Quality bar

- Every perf summary names the machine, driver and commit.

## 10. Performance budget

- Hard gate per preset: p99 ≤ 16.7 ms. Goal at High 2560x1440: p95 ≤ 8.33 ms.

## 11. Comfort, accessibility and privacy

- Presets are reachable from the settings card and survive restarts.

## 12. Failure modes

- GPU timestamps unavailable: CPU-only timing with a warning in the summary.

## 13. Cross-platform

- This story is the portability gate: static checks plus cross-target companion builds.

## 14. Test strategy

Automated evidence:
- tools/perf.sh --preset high --res 2560x1440 --path arrival
- tools/portability-check.sh
- tools/godot-test.sh game/tests/settings

Manual acceptance:
- none (budget approvals happen in e01s20)

## 15. Steps

1. Presets as data with persistence and a settings test → verify: `tools/godot-test.sh game/tests/settings`
2. Bench paths, frame-time capture and summary JSON on the testbench world → verify: `tools/perf.sh --world testbench --preset high --res 1920x1080 --path orbit`
3. Budgets file and comparison → verify: `tools/perf-compare.sh review/perf/budgets.yaml`
4. Export presets for Linux, Windows and macOS with both texture families → verify: `tools/portability-check.sh --exports`
5. OS-code isolation and companion cross-target builds → verify: `tools/portability-check.sh`

## 16. Out of scope

- Running on Windows/macOS hardware, signing and packaging (roadmap e05).
- VR performance (archived e01s21).

## 17. Acceptance criteria

- **AC1.** Four presets exist as data, apply live, persist, and the settings test passes.
- **AC2.** `tools/perf.sh` writes per-frame CSV and a summary with p50/p95/p99, GPU, driver, CPU and resolution for 1920x1080, 2560x1440 and 3840x2160.
- **AC3.** `tools/perf-compare.sh` fails when any preset's p99 exceeds 16.7 ms, and reports the High 2560x1440 p95 against the 8.33 ms goal.
- **AC4.** Export presets for Linux, Windows and macOS exist with S3TC/BPTC and ETC2/ASTC imports enabled.
- **AC5.** `tools/portability-check.sh` fails on OS-specific code outside the platform folders, absolute paths in res://, or a companion cross build failure.

## 18. Verification Script (Step-by-Step)

1. Run `tools/check.sh perf-portability` and confirm exit 0.
2. Open the latest summary.json and read the p95 at High 2560x1440.

## 19. Risks

- Forward+ effects cost more than the budget once Meridian is full. Mitigation: presets trim SSR/SSIL/volumetrics first, and measurement starts early on testbench and continues per art story.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: Windows and macOS are checked statically and by cross builds only; no runtime test on those OSes in e01
