# 0003: Use Forward+ for desktop

Meridian needs screen-space lighting and volumetric fog. Keep Forward+ on desktop, with Vulkan or D3D12 where available and Metal on macOS. Compatibility is unsupported for Meridian in e01. Import S3TC/BPTC for desktop x64 and ETC2/ASTC for Apple silicon. Export presets and cross-compilation do not prove runtime support.

Press Esc to change the graphics preset. Low uses spatial FSR at 77% render scale, coarser mesh LODs, 2x anisotropy, and lighter scene detail for weak GPUs. Low and Medium drop screen-space effects. Selecting a preset resets the individual effect switches.

Run `tools/perf.sh --preset high --res 2560x1440 --path arrival` for the Test Bench. The fixed offscreen viewport renders a clear noon desk fixture. `orbit`, `arrival` and `walk-to-desk` advance by frame index. After 120 warmup frames, record 600 frames with vsync disabled. CPU and GPU columns are viewport render timings. Total is elapsed time between completed draw callbacks, not their sum or a measurement of monitor presentation.

`tools/perf-compare.sh review/perf/budgets.yaml` checks all saved runs. Append summary paths to check only those runs. The p99 limit is binding. The High 1440p p95 goal is advisory until Meridian acceptance in e01s20. Test Bench results do not establish Meridian performance.
