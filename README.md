# ovis-world
[Install and connect on Linux](packaging/linux/README.md), then launch **Ovis World** or run `~/.local/bin/ovis-world`. You arrive by lift in Meridian. The Reading Room mirrors existing Ovis agents. Closing World disconnects the companion, not the agents.

## Play and controls

- **Walk:** Move with WASD and look with the mouse or arrow keys. Aim at a target and press E or left-click to interact. Click the floor to walk. Tab / Shift+Tab cycles targets and Enter activates. Escape or a quick right-click backs out or opens settings when idle.
- **Board:** Select the board, use Up/Down or Page Up/Down, then Enter to call an agent to the desk. Browsing is passive. Sitting can mark a finished turn seen and requests control of that real terminal. World does not force takeover or resize the shared PTY.
- **Desk:** Sit down and check the agent and prompt before typing. The terminal takes WASD, V and Tab. Enter submits, Shift+Enter adds a line. Keys can answer an approval or reach a shell. After losing focus, reconnecting or switching agents, check the prompt again. Click the monitor or press Enter to resume without submitting.
- **Read:** The monitor follows the prompt. Wheel or Shift+Page Up/Down scrolls through the screen and history. Ctrl+wheel zooms, Shift+wheel pans sideways and Shift+End returns to live output. F11 toggles fullscreen, where Ctrl+0 toggles fit.
- **Dictate:** Hold Ctrl+Shift+Space for up to 60 seconds, then release to insert text. Review it in the native prompt and press Enter yourself. No separate composer or Send card. Escape cancels a take, interrupts a spoken reply, closes fullscreen or leaves the desk, one layer at a time. Cancellation cannot undo delivered input. If delivery is uncertain, inspect the terminal before retrying.

See [offline dictation](companion/local-stt/README.md) and [desk safety limits](docs/live-desk.md#native-input), including the race when another program takes over the same PTY.

## Development

On Linux x86_64, install Git LFS, Bun 1.4.5, curl and unzip. Blender 5.3.0 is for art work. From the repository root:

```sh
git lfs install
git lfs pull
tools/fetch-godot.sh
OVIS_SRC=/path/to/ovis tools/fetch-ovis.sh
bun install --cwd companion --frozen-lockfile
tools/godot.sh --headless --path game --import
tools/doctor.sh
tools/check.sh foundation
```

Use a clone with the SDK commit in `tools/pins/ovis.lock`, or omit `OVIS_SRC` if you have private repository access. `tools/fetch-ovis.sh --verify` checks the vendored tree, including Ghostty WASM. Run `tools/godot.sh --path game` to play from source or `tools/integration.sh acceptance` to exercise the real scene with synthetic sessions.

The Godot fetcher verifies the official Godot 4.8-stable editor and export template archive in `tools/bin/`. Run `tools/fetch-godot.sh --verify` to recheck them. Delete a damaged archive before downloading it again. Open the project with `tools/godot.sh --editor --path game`.

Run `tools/check.sh all` for both projects or choose `game` or `companion`. For a single test directory, run `tools/godot-test.sh game/tests/selftest`. Add `test_*.gd` files extending `res://tests/case.gd` with synchronous `func test_*() -> void` methods. Use `check(condition, message)` for assertions. The runner exits 1 on failure and 2 on parse errors.
