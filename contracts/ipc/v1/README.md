# Desktop link handoff

`Session` (s05) owns **one** launcher, outside the replaceable world scene. Add it on desktop startup, not during scene validation or unrelated headless tests:

```gdscript
const Launcher = preload("res://platform/companion_launcher.gd")
var launcher := Launcher.new()
var link := launcher.link

func _ready() -> void:
    add_child(launcher)
```

- Source checkout: after `tools/fetch-ovis.sh` and `bun install --cwd companion --frozen-lockfile`, start the desktop project with `tools/godot.sh --path game` once the Session hook above is installed. The editor binary runs `bun --cwd <companion> src/main.ts`. Do not start the companion from a terminal or record its stdout: the private bootstrap pipe carries the one-use token.
- Export: place `ovis-world-companion` (`.exe` on Windows) next to the game executable. The launcher uses the same pipe and handshake as the editor.
- Synthetic Linux check: `tools/integration.sh lifecycle` owns its own launcher, isolated config and fake host. It loads Test Bench when present, exercises a live patch and restart, then tests both exit paths. No user config or running Ovis is required.
- Configured read-only mode: the companion reads `ovis-world/config.json` under the user config directory (`$XDG_CONFIG_HOME` or `~/.config` on Linux). Set `url` and optionally `token_env` naming `OVIS_TOKEN` or `OVIS_DEVICE_TOKEN`. Without valid config, IPC still works but makes no host requests. Discovery uses passive lists and observe events only. It does not attach a terminal or submit actions.

Use `link.state_changed` for transport transitions, `link.status()` for display and `link.received(frame)` for `link.state` updates. `READY` means authenticated IPC, not a populated roster. Read `link.mirror.agents` and `.machines` on `link.mirror.changed` and on initial world bind. Treat them as read-only. Ignore revision comparisons across restarts: a snapshot replaces both dictionaries and may lower `.rev`. A gap sets `.needs_snapshot` until a replacement arrives. On shutdown `launcher.stop()` or removing the launcher from the tree sends `bye`; never do this on world switch.
