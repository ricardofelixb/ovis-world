# ovis-world

> **Community project.** Ovis World is a community project built on the [Ovis](https://github.com/devswha/ovis) SDK. It is not an official Ovis release. The Ovis name is used with the permission of Ovis author hako.

[Install and connect on Linux](packaging/linux/README.md), then launch **Ovis World** or run `~/.local/bin/ovis-world`. Release zips are also built for [macOS on Apple Silicon](packaging/macos/README.md) and [Windows x86_64](packaging/windows/README.md). You arrive on floor 01 of Meridian unless you’ve starred a starting floor. Each connected machine has its own floor, even with no agents. Each floor has three rooms with four desks apiece. Agents sit by workspace, and a machine gets more floors as its rooms fill up. Closing World disconnects the companion, not the agents.

## Play and controls

- **Walk:** Move with WASD. Hold either Shift key to sprint. Look with the mouse or arrow keys. Aim at a target and press E to quick-travel there with a brief fade, or press Enter or left-click to walk over. Click the floor to walk. Tab / Shift+Tab selects a named target on this floor; press E to quick-travel with a brief fade, or Enter to walk. Looking around returns E to what you are facing. Press G (Y on a controller) or click a notification or the top-right waiting badge to jump straight to the next waiting or finished agent, even across floors. On a gamepad use the shoulders to cycle, A to walk and B to back out. Escape or a quick right-click backs out or opens settings when idle.
- **Find a desk:** The board lists floor, desk, machine and workspace. Browse with Up/Down, Page Up/Down, Enter or a click. Browsing never moves or opens an agent. Room signs show the workspace name. Facing the board, turn right for desks 01–04 or left for desks 05–08. Continue left past the salon and through the bookshelves for desks 09–12.
- **Change floors:** Face the FLOORS panel by the lift and press E, or Tab to **Choose floor** and press Enter. The directory lists each floor's machine and the workspaces in rooms A, B and C. The round button shows the floor number. If a machine spans several floors, the count below the button tells you which of its floors you're on. Use Up/Down and Enter or click a floor. Escape cancels.
- **Set your starting floor:** Click a star in the directory, or highlight a floor and press F (Y on a controller). If you’ve rebound F, use the key shown below the list. A filled star marks where you’ll start next time on this device. Select another star to replace it, or the same star to clear it. Neither action moves you. If that floor is gone, you’ll start on the machine’s first floor. If the machine is missing, you’ll start on floor 01 and keep the star for next time.
- **Hire an agent or start a new workspace:** Aim at a vacant desk with **E · Hire agent** and press E to quick-travel or click to walk. You can also select it with Tab and press E or Enter. You need live drive access to that floor's machine. In an empty room, choose an open workspace on that machine or pick **New workspace…** at the bottom to browse folders in Ovis, optionally name the workspace, and launch an agent there. In an occupied room, the agent joins that room's workspace. When all three rooms on a floor are occupied, open the floor directory and click **+ New workspace** or press N (X on a controller) on any drive-capable floor to launch a new workspace onto an overflow floor. Pick a harness and optionally add an assignment. Ovis may hold it for review.
- **Confirm or cancel:** Tab between fields and use the arrow keys and Enter in menus. Enter in the assignment field never launches an agent. Click **Hire** or focus it and press Enter to start the agent in Ovis; the card closes right away and launch status appears in a top notice. Escape or **Cancel** backs out before confirmation, and a launch cannot be canceled once confirmed. If the start is unknown, check Ovis before hiring again.
- **Helpers:** Aim at **+N** and press E to cycle the miniatures. Select a helper to read its terminal at the parent desk. Helpers are read-only, even when seated alone. Watching one never marks a turn seen.
- **Desk:** Sitting with a lead can mark a finished turn seen and requests control without forcing takeover or resizing the shared terminal. Check the agent and prompt before typing. The terminal takes WASD, V and Tab. Enter submits, Shift+Enter adds a line. Keys can answer an approval or reach a shell. After window focus returns, click the monitor or press Enter to resume without submitting. After a reconnect or a change of occupant, select the agent again.
- **Read:** The monitor follows the prompt. Wheel or Shift+Page Up/Down scrolls through the screen and history. Ctrl+wheel zooms, Shift+wheel pans sideways and Shift+End returns to live output. F11 toggles fullscreen, where Ctrl+0 toggles fit.
- **Dictate:** Hold Ctrl+Shift+Space for up to 60 seconds, then release to insert text. Review it in the native prompt and press Enter yourself. No separate composer or Send card. Escape cancels a take, interrupts a spoken reply, closes fullscreen or leaves the desk, one layer at a time. Cancellation cannot undo delivered input. If delivery is uncertain, inspect the terminal before retrying.
- **Spoken replies:** Spoken replies activate automatically when the connected Ovis host provides `/api/speech`, and stay quietly off on hosts without it. You can also turn them off in settings.

See [offline dictation](companion/local-stt/README.md) and [desk safety limits](docs/live-desk.md#native-input), including the race when another program takes over the same PTY.

## Development

On Linux x86_64, install Git LFS, Bun 1.4.5, curl and unzip. Blender 5.3.0 is for art work. From the repository root:

```sh
git lfs install
git lfs pull
tools/fetch-godot.sh
tools/fetch-ovis.sh
bun install --cwd companion --frozen-lockfile
tools/godot.sh --headless --path game --import
tools/doctor.sh
tools/check.sh foundation
```

`tools/fetch-ovis.sh` fetches public upstream Ovis directly at the commit pinned in `tools/pins/ovis.lock`. Set `OVIS_SRC=/path/to/ovis` as an optional override if you prefer to vendor from a local checkout. `tools/fetch-ovis.sh --verify` checks the vendored tree, including Ghostty WASM. Run `tools/godot.sh --path game` to play from source or `tools/integration.sh acceptance` to exercise the real scene with synthetic sessions.

The Godot fetcher verifies the official Godot 4.8-stable editor and export template archive in `tools/bin/`. Run `tools/fetch-godot.sh --verify` to recheck them. Delete a damaged archive before downloading it again. Open the project with `tools/godot.sh --editor --path game`.

Run `tools/check.sh all` for both projects or choose `game` or `companion`. For a single test directory, run `tools/godot-test.sh game/tests/selftest`. Add `test_*.gd` files extending `res://tests/case.gd` with synchronous `func test_*() -> void` methods. Use `check(condition, message)` for assertions. The runner exits 1 on failure and 2 on parse errors.
