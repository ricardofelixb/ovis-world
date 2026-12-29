# 0003: Use Forward+ for desktop

Meridian needs screen-space lighting and volumetric fog. Keep Forward+ on desktop, with Vulkan or D3D12 where available and Metal on macOS. Compatibility is unsupported for Meridian in e01. Import S3TC/BPTC for desktop x64 and ETC2/ASTC for Apple silicon. Export presets and cross-compilation do not prove runtime support.

Press Esc to change the graphics preset or adjust **Render resolution** from 50% to 150%. Below 100% the game uses spatial FSR. At 100% and above it uses bilinear scaling. Low starts at 77% and uses coarser mesh LODs, 2x anisotropy, and lighter scene detail for weak GPUs. The other presets start at 100%. Low and Medium drop screen-space effects. Selecting a preset resets render resolution and the individual effect switches to that preset's defaults.

## Interpreting frame times

The absolute p99 limit of 16.7 ms, about 60 FPS, applies to a controlled run on the otherwise idle reference desktop: RTX 4090 and i9-14900KF. The reference workload is [Meridian on High at 2560x1440](../../review/perf/e01s20/frames.json). The comparator applies the same p99 limit across all presets. The High 2560x1440 p95 goal of 8.33 ms is advisory.

If a game or other agents share the GPU, use timings only for comparison:

1. Keep the user's game running. Run GPU tests one at a time.
2. Benchmark the base commit and the change under similar load with the same scene, path, preset and resolution.
3. Report both timings, the difference, the load and any failed checks. A nonzero exit still means failure.

Flag real regressions, but don't block a change or reduce quality solely because a shared GPU missed the limit. Rerun on the otherwise idle reference desktop to assess absolute performance.

## Running benchmarks

`tools/perf.sh` defaults to Meridian. Run `tools/perf.sh --world testbench --preset high --res 2560x1440 --path arrival` for the Test Bench. Its fixed offscreen viewport renders a clear noon desk fixture. `orbit`, `arrival` and `walk-to-desk` advance by frame index. After 120 warmup frames, record 600 frames with vsync disabled. CPU and GPU columns are viewport render timings. Total is elapsed time between completed draw callbacks, not their sum or a measurement of monitor presentation. Test Bench results do not establish Meridian performance.

`tools/perf-compare.sh review/perf/budgets.yaml` discovers only `review/perf/out/*/summary.json`. Append explicit summary paths to check just those files. `tools/perf.sh --path all` writes nested summaries and passes them explicitly to the comparator at 2560x1440. The 4K acceptance run records timings without gating on them.

`all` runs eight paths in the full game against an isolated fake herdr-core socket. `tools/perf.sh --live --path pan` runs one of them, or a comma-separated list. `floor-tour` walks a bare camera around the whole floor. `pan` stands still and turns with the look keys. `pan-mouse` turns with the mouse and `pan-no-blur` turns without motion blur; `all` leaves both out.
