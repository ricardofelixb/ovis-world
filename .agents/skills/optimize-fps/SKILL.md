---
name: optimize-fps
description: >-
  Run a manual world FPS optimization pass (Meridian or Selva) on Ultra at
  1440p, with High as a check: measure 2,000-frame baselines across all eight
  paths, optimize 0.1% lows, 1% lows, and median frame time without losing
  visual fidelity, verify before and after with screenshot diffs, and open a PR.
disable-model-invocation: true
---

# Optimize FPS

Optimize a playable world's (`meridian` or `selva`) **0.1% low FPS**, **1% low FPS**, and **median FPS** on **Ultra** at **2560x1440** without sacrificing visual fidelity. Ultra is the target. High is a check: its short frames expose CPU hitches that Ultra hides behind the GPU, and it shows whether an Ultra change slows High. Track p99.9 ms and p99 ms separately. Each low FPS value uses the mean frame time of the slowest frames, not the percentile cutoff.

## Rules

- **No quality cheats.** Never lower a preset's starting resolution or other quality settings in `game/core/settings/presets.gd`, disable lighting/fog/reflection/shadow features, or relax `review/perf/budgets.yaml` just to raise FPS.
- **Fair measurements.** Run on an idle PC: no game, no other agents, no GPU job. Check `nvidia-smi` and `uptime` first. If it isn't idle, wait or note the load clearly, and keep it the same before and after.
- **Ultra first.** Pick work that improves Ultra. Fix a problem seen only on High if it is a real hitch in play, such as main-thread work or a shader compile, or if your change caused it.
- **No target FPS.** Fast enough is never a reason to stop. Any gain that repeats counts, in the lows or the median.
- **One or two fixes per pass.** Fix the worst stutters first and ship them. When no stutter repeats, cut Ultra's GPU time with identical output. Skip the PR only when nothing you tried gave a gain that repeats, and report each idea with its numbers.
- **Work on a branch.** Branch from `main` in a dedicated worktree or feature branch. Never commit directly to `main`.
- **Keep it portable.** Do not add OS-specific calls outside `game/platform/` or `companion/src/platform/`.
- **Do not auto-merge.** Open the PR for review and leave merging to the user unless explicitly told to merge.

## 1. Measure baseline and save reference visuals

Run Ultra three times and High once across all eight paths, about 6 minutes on the idle reference desktop. Keep 2,000 frames per path. The 0.1% low is only the slowest two frames, so the median of three runs keeps one random hiccup from looking like a stutter. High's single run has no such protection: repeat a bad High path with `--runs 3` before believing it.

Each run starts the game on the preset it measures, like a player with that preset saved.

`pan` stands still and turns the player's camera with the look keys, through the real controls, gaze and motion blur. `orbit` moves a bare camera around a desk and skips all of those.

`floor-tour` walks a bare camera around the entire playable floor (in Meridian: library, salon, studio, lobby, team room, east bay and gallery; in Selva: Bamboo Study, Salon, Canopy Veranda, Arrival Runner, River Hall and East Lounge). The other paths stay near a desk or arrival, so this is the one that finds a slow room. The frame number of a slow frame in `frames.csv` tells you where on the route it was. No path covers the lift ride or the office overview.

On Linux, benchmarks and review screenshots use a private headless `sway` display when `WAYLAND_DISPLAY` is set. If your shell lacks it or overrides the driver, export `OVIS_DISPLAY_DRIVER=wayland` before running either tool. If isolation fails, stop rather than switching to the desktop. Use the same driver for both snapshots.

Pass `--world <world>` (`meridian` by default, or `selva`) to measure a specific world:

```sh
python3 .agents/skills/optimize-fps/scripts/measure.py run \
  --world meridian \
  --presets ultra,high \
  --res 2560x1440 \
  --frames 2000 \
  --runs 3,1 \
  --out review/perf/out/baseline.json
```

Capture reference visuals before editing (`night` for Meridian; `selva-night`, `selva-day`, and `selva-rain` for Selva). `tools/review/shots.ts` uses the same display settings as the benchmark. Both output directories are gitignored.

```sh
(
  set -euo pipefail
  mkdir -p review/out
  stage=$(mktemp -d review/out/baseline-stage-XXXXXX)
  trap 'rm -rf "$stage"' EXIT
  for preset in ultra high; do
    for suite in night; do # or: selva-night selva-day selva-rain
      bun tools/review/shots.ts "$suite" --preset "$preset"
      cp -r "review/out/$suite" "$stage/baseline-${preset}-${suite}"
    done
  done
  for preset in ultra high; do
    for suite in night; do # or: selva-night selva-day selva-rain
      rm -rf "review/out/baseline-${preset}-${suite}"
      mv "$stage/baseline-${preset}-${suite}" "review/out/baseline-${preset}-${suite}"
    done
  done
)
```

For Meridian, also capture `rain` or `dusk` (`bun tools/review/shots.ts rain --preset ultra`, etc.) if you plan to touch atmosphere, weather, or lighting.

Inspect the baseline table:
- Find the worst paths for **0.1% low FPS** and **1% low FPS** on Ultra. Pick one or two. Then look at High for hitches that Ultra hides.
- If `pan` is slow, run `--paths pan,pan-mouse,pan-no-blur` once to tell keys, mouse and motion blur apart. `all` leaves the last two out.
- Compare the viewport CPU / GPU timings on the slowest 1% frames against end-to-end `p99.9 ms` / `p99 ms`, and inspect the worst frames in `frames.csv` (listed under `summaries` in `review/perf/out/baseline.json`). If end-to-end frame time is much higher than viewport CPU + GPU, investigate stalls outside the SubViewport render pass (main-thread script work, scene/resource hitches, terminal redraws, or compositor/driver contention).

## 2. Profile and optimize

Inspect the relevant code in `game/worlds/<world>/`, `game/decor/`, and `game/core/` before changing anything. Target real root causes of tail spikes and frame cost:

- **CPU / 0.1% low spikes:** per-frame allocations, repeated `find_child` or tree walks, redundant node/material/environment updates when state did not change, shader compilation hitches, unnecessary physics/signal work, or terminal redraw churn.
- **GPU / mostly Ultra:** usually Ultra's limit, so start here when no stutter repeats and its viewport GPU time is close to the frame time. Look for redundant shadow casters or overly wide shadow distances, expensive shader branches/samples that can be simplified with identical output, unnecessary transparent overdraw, unbatched static meshes (`MultiMeshInstance3D` or merged surfaces), or reflection/subviewport updates running when nothing moved.

Between edits, measure only the path and preset you're fixing, which takes under 30 seconds on an idle PC:

```sh
quick() {
  python3 .agents/skills/optimize-fps/scripts/measure.py run \
    --world meridian --presets ultra --paths pan --out "review/perf/out/quick-$1.json"
}
quick before
# edit
quick after
python3 .agents/skills/optimize-fps/scripts/measure.py compare \
  review/perf/out/quick-before.json review/perf/out/quick-after.json
```

Compare quick runs only with each other. A path run alone starts colder than the same path in the full suite.

Make focused, incremental edits. If you test an idea that does not measurably improve frame times or harms another path, revert it.

## 3. Re-measure and verify fidelity

Re-run the exact same benchmark suite after your edits:

```sh
python3 .agents/skills/optimize-fps/scripts/measure.py run \
  --world meridian \
  --presets ultra,high \
  --res 2560x1440 \
  --frames 2000 \
  --runs 3,1 \
  --out review/perf/out/after.json

python3 .agents/skills/optimize-fps/scripts/measure.py compare \
  review/perf/out/baseline.json \
  review/perf/out/after.json
```

Confirm:
- The 0.1% low, 1% low or median improved on the target paths, with no regression in the other two or on other paths or presets.
- A regression is real only if it repeats. For each one listed, measure that preset and path alone, old and new code in turn, six runs each, and compare the medians. Say in the PR what you found.
- Visual fidelity held by re-rendering the reference suites and comparing RMSE against your saved baselines:

```sh
(
  set -euo pipefail
  for preset in ultra high; do
    for suite in night; do # or: selva-night selva-day selva-rain
      bun tools/review/shots.ts "$suite" --preset "$preset"
      for f in "review/out/baseline-${preset}-${suite}"/*.png; do
        name=$(basename "$f")
        rc=0
        magick compare -metric RMSE "$f" "review/out/${suite}/$name" null: || rc=$?
        [ "$rc" -le 1 ]
      done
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
- The full markdown table from `measure.py compare` for Ultra and High at 1440p, plus the run counts, hardware and drivers from `after.json`.
- Visual fidelity verification (before/after RMSE or screenshots).
- Exact checks run and their results.
