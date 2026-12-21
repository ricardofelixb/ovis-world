# Godot runs

Never open visible Godot windows on the user's desktop.

- For non-rendered tests, use `--headless` via `tools/godot-test.sh` or the headless modes of `tools/integration.sh`.
- On Linux Wayland, run every rendered or GPU command through `tools/headless-wayland.sh` with `--display-driver wayland`. Prefer `tools/shots.sh`, `tools/perf.sh`, `tools/legibility.sh`, or `tools/audio-check.sh`. Set `OVIS_DISPLAY_DRIVER=wayland` if detection is uncertain.
- For custom renders, use `OVIS_HEADLESS_WAYLAND=required tools/headless-wayland.sh tools/godot.sh --display-driver wayland --path game …`. If isolation is unavailable, stop. Never use `OVIS_HEADLESS_WAYLAND=0`, `--display-driver x11`, or bare `tools/godot.sh --path game`.
