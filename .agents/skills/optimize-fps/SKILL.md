---
name: optimize-fps
description: >-
  Run a manual Meridian FPS optimization pass: measure 2,000-frame High and
  Ultra 1440p baselines across all six paths, optimize 0.1% lows, 1% lows, and
  median frame time without losing visual fidelity, verify before and after
  with screenshot diffs, and open a PR.
disable-model-invocation: true
---

# Optimize FPS

Optimize Meridian's **0.1% low FPS**, **1% low FPS**, and **median FPS** on **High** and **Ultra** at **2560x1440** without sacrificing visual fidelity. Track p99.9 ms and p99 ms separately. Each low FPS value uses the mean frame time of the slowest frames, not the percentile cutoff.

## Rules

- **No quality cheats.** Never lower preset parameters in `game/core/settings/presets.gd`, drop Ultra supersampling, disable lighting/fog/reflection/shadow features, or relax `review/perf/budgets.yaml` just to raise FPS.
- **Fair measurements.** Run before and after benchmarks under matching desktop GPU load. If another GPU-heavy job is running, wait or note it clearly.
- **Work on a branch.** Branch from `main` in a dedicated worktree or feature branch. Never commit directly to `main`.
- **Keep it portable.** Do not add OS-specific calls outside `game/platform/` or `companion/src/platform/`.
- **Do not auto-merge.** Open the PR for review and leave merging to the user unless explicitly told to merge.

## 1. Measure baseline and save reference visuals

Run each preset once across all six paths. Keep 2,000 frames per path so the 0.1% low uses the slowest two frames and the 1% low uses the slowest 20. If desktop GPU load is noisy, use `--runs 3` for both snapshots to take the median across runs.

On Linux, benchmarks use `--display-driver wayland` when `WAYLAND_DISPLAY` is set and X11 otherwise. If your shell lacks `WAYLAND_DISPLAY`, set it to the active Wayland socket name. Use `OVIS_DISPLAY_DRIVER=x11` or `OVIS_DISPLAY_DRIVER=wayland` to override detection. Use the same driver for both snapshots.

On Linux with `sway` installed, Wayland benchmarks automatically use a private headless display. No window appears on your desktop, and switching workspaces cannot throttle the run. Set `OVIS_HEADLESS_WAYLAND=0` to disable isolation. If disabled or `sway` is unavailable, keep the benchmark workspace active to avoid 1 FPS throttling.

```sh
python3 .agents/skills/optimize-fps/scripts/measure.py run \
  --presets high,ultra \
  --res 2560x1440 \
  --frames 2000 \
  --runs 1 \
  --out review/perf/out/baseline.json
```

Capture reference visuals before editing. `tools/review/shots.ts` still uses X11 through `tools/review/render.sh`. For screenshots only, if `DISPLAY` is unset, set it to the active XWayland display, for example `DISPLAY=:1` for `/tmp/.X11-unix/X1`. Both output directories are gitignored.

```sh
(
  set -euo pipefail
  mkdir -p review/out
  stage=$(mktemp -d review/out/baseline-stage-XXXXXX)
  trap 'rm -rf "$stage"' EXIT
  for preset in high ultra; do
    bun tools/review/shots.ts night --preset "$preset"
    cp -r review/out/night "$stage/baseline-${preset}-night"
  done
  for preset in high ultra; do
    rm -rf "review/out/baseline-${preset}-night"
    mv "$stage/baseline-${preset}-night" "review/out/baseline-${preset}-night"
  done
)
```

Also capture `rain` or `dusk` (`bun tools/review/shots.ts rain --preset ultra`, etc.) if you plan to touch atmosphere, weather, or lighting.

Inspect the baseline table:
- Find the worst paths for **0.1% low FPS** and **1% low FPS** on both High and Ultra.
- Compare the viewport CPU / GPU timings on the slowest 1% frames against end-to-end `p99.9 ms` / `p99 ms`, and inspect the worst frames in `frames.csv` (listed under `summaries` in `review/perf/out/baseline.json`). If end-to-end frame time is much higher than viewport CPU + GPU, investigate stalls outside the SubViewport render pass (main-thread script work, scene/resource hitches, terminal redraws, or compositor/driver contention).

## 2. Profile and optimize

Inspect the relevant code in `game/worlds/meridian/` and `game/core/` before changing anything. Target real root causes of tail spikes and frame cost:

- **CPU / 0.1% low spikes:** per-frame allocations, repeated `find_child` or tree walks, redundant node/material/environment updates when state did not change, shader compilation hitches, unnecessary physics/signal work, or terminal redraw churn.
- **GPU / Ultra and High cost:** redundant shadow casters or overly wide shadow distances, expensive shader branches/samples that can be simplified with identical output, unnecessary transparent overdraw, unbatched static meshes (`MultiMeshInstance3D` or merged surfaces), or reflection/subviewport updates running when nothing moved.

Make focused, incremental edits. If you test an idea that does not measurably improve frame times or harms another path, revert it.

## 3. Re-measure and verify fidelity

Re-run the exact same benchmark suite after your edits:

```sh
python3 .agents/skills/optimize-fps/scripts/measure.py run \
  --presets high,ultra \
  --res 2560x1440 \
  --frames 2000 \
  --runs 1 \
  --out review/perf/out/after.json

python3 .agents/skills/optimize-fps/scripts/measure.py compare \
  review/perf/out/baseline.json \
  review/perf/out/after.json
```

Confirm:
- 0.1% lows, 1% lows, and median improved on the target paths without regressing other paths or presets.
- Visual fidelity held by re-rendering the reference suites and comparing RMSE against your saved baselines:

```sh
(
  set -euo pipefail
  for preset in high ultra; do
    bun tools/review/shots.ts night --preset "$preset"
    for f in "review/out/baseline-${preset}-night"/*.png; do
      name=$(basename "$f")
      rc=0
      magick compare -metric RMSE "$f" "review/out/night/$name" null: || rc=$?
      [ "$rc" -le 1 ]
    done
  done
)
```

Also run `tools/shots.sh night` if golden baselines apply, and inspect any image with non-zero RMSE visually to verify no visible degradation.

Run repo checks before committing:

```sh
tools/check.sh perf-portability
python3 -m unittest tools/tests/perf.py
tools/check.sh game
```

Run `tools/check.sh companion` too if you touched `companion/`.

## 4. Open a PR

Commit cleanly with Conventional Commits (`perf(<scope>): ...`) explaining why each change speeds up frames without hurting visual quality.

Push the branch and open a PR that includes:
- Summary of the bottlenecks found and what each optimization changed.
- The full markdown table from `measure.py compare` for High and Ultra at 1440p, plus the run count, hardware and drivers from `after.json`.
- Visual fidelity verification (before/after RMSE or screenshots).
- Exact checks run and their results.
