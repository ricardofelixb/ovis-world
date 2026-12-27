# Ovis World

A 3D studio you walk through to check on your Ovis agents.

> Ovis World is a community project built on the [Ovis](https://github.com/devswha/ovis) SDK. It is not an official Ovis release. The Ovis name is used with the permission of Ovis author hako.

https://github.com/user-attachments/assets/87e1f339-3384-4864-b8ab-22198d30ad3c

Each machine on your Ovis host gets a floor, and each agent gets a desk. The desk monitor shows what the agent is doing, and its helpers sit beside it as miniatures. Sit down to type into the agent's real terminal or dictate to it, and hire or dismiss agents from the floor.

## Tour

![Seven agent pets sitting in a row on the Meridian floor at night, with the city skyline behind them](docs/screenshots/cast-lineup.jpg)

The pet at each desk shows which harness runs there. From left, Antigravity, Hermes, Claude Code, Pi, Codex and OpenCode. The sheep sits in for any other agent.

![A Codex agent at its desk with two helper miniatures](docs/screenshots/desk-companion.jpg)

A Codex agent on step 3 of 5, with two helpers running beside it.

![The seated terminal showing a Codex session](docs/screenshots/seated-terminal.jpg)

Seated at the desk. Your keys go to the agent's terminal.

![The Meridian directory board listing four agents](docs/screenshots/directory-board.jpg)

The directory lists agents that need you first, then the ones at work.

![The reading room at night with bookshelves, armchairs and occupied desks](docs/screenshots/reading-room.jpg)

The reading room after dark.

## Install

Download a build from [Releases](../../releases) and follow the guide for [Linux](packaging/linux/README.md), [macOS](packaging/macos/README.md) or [Windows](packaging/windows/README.md).

1. Run Ovis on the machine that runs your agents.
2. Set `url` in `ovis-world/config.json` to your Ovis host. Your platform guide says where that file lives.
3. Launch Ovis World. You arrive on floor 01 of Meridian.

## Play and controls

| Action | Keys |
| --- | --- |
| Walk and look | WASD and mouse, hold Shift to sprint |
| Go to what you aim at | E to quick-travel, Enter or click to walk |
| Select a lead agent | Tab / Shift+Tab |
| Jump to the next agent waiting on you | Ctrl+Shift+E or click a notification |
| Step back or forward through visited agents | Ctrl+Shift+Left / Ctrl+Shift+Right |
| Jump between live leads across all floors while roaming | Ctrl+Tab / Ctrl+Shift+Tab |
| Change floors | Ctrl+Shift+F anywhere, or E at the FLOORS panel by the lift |
| Browse all notes while walking | B |
| Open the current workspace notebook, including while seated | Ctrl+Shift+N |
| Search agents on every floor and go to one, with your subscription usage on top | Ctrl+Shift+A |
| Office overview | Ctrl+Shift+O opens or closes the overview, even while seated. Arrows, WASD or HJKL move between desks. Tab / Shift+Tab cycles through agents on this floor. Enter, Space or click visits a desk. PageUp / PageDown, `[` / `]`, 1–9, the wheel or a row click switches floors. Left past the first desk focuses the floor list, then Up / Down switches floors and Right or Enter returns to desks. Esc closes. |
| Star your starting floor | F in the floor directory |
| Hire an agent | E at a vacant desk |
| Talk to an agent or helper | Aim and tap V to record, tap again to send, Esc to cancel |
| Broadcast silently to room or floor | Tap Alt+V to record (room inside, floor in lobby), tap again to send, Esc to cancel |
| Hear the last thing an agent wrote | Aim and tap R to play, tap R again or Esc to stop |
| Send a lead on break | Alt+D while looking at the agent or using their terminal. The desk opens up and the session keeps running. |
| Use a laptop | Look at a lounge pet to see their name and status. Press E to use their laptop. |
| Call a lead back | Alt+D at the laptop lets you watch the lead walk back without opening a terminal. To join them at the desk, press Enter on the lounge agent in the overview or E at a compatible empty desk. If all matching desks are full, choose another lead to swap with. |
| Dismiss a lead agent | X, or the close button while seated |
| Watch helpers | E on **+N** to cycle them, read-only |
| Sit and type | Enter at a desk, Shift+Enter for a new line |
| Send Esc to the focused terminal | Esc keeps you seated, even in fullscreen |
| Stand up | Ctrl+Shift+Q, even in fullscreen, or click outside the seated panel |
| Scroll, zoom, toggle fullscreen | Wheel, Ctrl+wheel, F11 |
| Copy and paste in the terminal | Drag to copy on release, Ctrl+Shift+C to copy again. Paste with Ctrl+V (Cmd+V on macOS) or Ctrl+Shift+V. Ctrl+C interrupts. |
| Open a link or a file an agent names | Click it in the terminal. A file opens inside World, from a whole path, a short one or a bare name. Pick one if several files match. Esc, **Close** or a click outside closes it. |
| Dictate | Hold Ctrl+Shift+Space, release, then press Enter yourself |
| Cancel dictation, close a menu or back out while roaming | Esc |

Pressing E on a Tab-selected lead leaves you standing in front of the agent, facing them. Jumps from search, alerts, Ctrl+Tab and the office overview do the same. Press V to talk or R to replay. Aim at the agent and press E or Enter to sit at the terminal.

Each floor has 12 desks and seven lounge couches. When a workspace runs out of compatible desks and rooms, new leads use free couches on a floor they share with that workspace before opening another floor. Lounge leads use laptops and stay there for the session unless you call them back.

While roaming, Tab and Ctrl+Tab go through the live leads in your room first, then the workspace's other rooms, then the rest of the floor; Ctrl+Tab then continues across the other floors. Add Shift to go backward. They start at the lead nearest the reticle in your room, or on the current floor if your room has none, and Ctrl+Tab crosses to another floor if this one has none. While seated, both shortcuts go to the terminal.

Open **Settings → Controls** to see shortcuts for Roaming, Office and Desk. Select a button under Roaming to change a shortcut.

Only **Talk (V)** and **Replay (R)** while roaming play spoken replies. When voices are turned on and both **Master** and **Voice** are above zero, the agent or helper reads its verified reply aloud. If it is still working after a V message, you hear its first answer as soon as World finds it, then the final message when the work ends. V reads no other progress. **R** reads the last thing the agent wrote, even while it is still working, without asking it anything. Press **R** or **Esc** to stop playback. To keep using the microphone without hearing replies, set **Voice** to zero. Seated typing and dictation always get silent replies.

**Privacy:** World makes its voices on your PC with [Pocket TTS](https://github.com/kyutai-labs/pocket-tts). The text it reads aloud for V and R never leaves your PC, but the desk preview’s privacy filters don’t apply. It can read private text aloud.

Your keys reach whatever runs in the agent's terminal, so check it before you press Enter. Read the [desk limits](docs/live-desk.md#native-input).

### Play on Quest

On Linux x86-64, choose **Settings → Enter VR**, then connect to your PC in WiVRn on the headset. Use **Y → Exit VR** to return to desktop. See [pairing, Quest controls and voice setup](docs/vr-session.md).

### Turn on voices

Voices are off until you open **Settings → Voices** and click **Turn on voices**. World never downloads them by itself. The click downloads about 360 MB: the Pocket TTS engine from its GitHub release, then the English model and 21 voices from Kyutai's Hugging Face repository. World checks every file before using it. You can close Settings while it downloads. Quitting the game cancels it.

Once they're installed, use **Play** to preview a voice, even without a connected machine, and heart the ones you want agents to use. Expand **Other voices** to find the rest. Each agent gets a voice from your favorites and keeps it when its identity is known.

The files go in the `voice` folder of World's data folder:

| System | Folder |
| --- | --- |
| Linux | `~/.local/share/ovis-world/voice`, or `$XDG_DATA_HOME/ovis-world/voice` |
| macOS | `~/Library/Application Support/ovis-world/voice` |
| Windows | `%LOCALAPPDATA%\ovis-world\voice` |

To delete them, click **Remove voices** in the same section. Your favorites are kept, and so is an empty `voice.lock` file beside the folder. If you uninstall World without doing that, delete both yourself.

### Set up speech to text

Talk (V) and dictation also need speech to text, which **Turn on voices** doesn't include. Replay (R) works without it. `transcribe_via` in `ovis-world/config.json` decides where your recording is transcribed:

- **On this PC**, `"offline"`, the default. If World says speech to text isn't installed on this PC, install the [local transcriber](companion/local-stt/README.md). It has an installer for Linux only, run from a copy of this repository. On macOS and Windows, use Ovis instead.
- **In Ovis**, `"vps"`. Your recording goes to your Ovis host, which sends it to the speech provider set there. If World says speech to text isn't set up in Ovis, open Ovis and add an OpenAI API key in **Settings → Voice input**.
- **Either**, `"auto"`. Ovis first, then this PC if the local transcriber is installed.
- **Off**, `"off"`.

Restart World after changing any of this.

### Notebooks

On an Ovis host with notes support, aim at a green journal beside a room board and press E or click to read that workspace's notes. The leather journal by the lounge lamp opens General on every floor. Press B while roaming to search all folders by title or path.

In the index, press J or K to browse and / to search titles and folders. Left and Right switch sections. The workspace bookmark matches the room name to a top-level folder. General shows root notes. Use All notes if you renamed a workspace.

Press Enter to write. Headings, bold text and lists format as you type. Click a checkbox or press Ctrl+Enter on a task to toggle it. Esc returns to the index. Press Esc again to close. The notebook remembers your place for this session.

Press Ctrl+N, enter a title and press Enter to start writing. The workspace bookmark saves in that folder. General and All notes create root notes. Creating notes requires an Ovis host with named note creation.

World saves after a pause in typing. Press Ctrl+S to save immediately. A failed save keeps your draft open. If another editor changed the note, copy your edits before discarding and reloading. Press Ctrl+Shift+D twice to confirm discard. Reduced motion skips the pickup and page turns.

## Build from source

You need Linux x86_64, Git LFS, Bun 1.4.5, curl and unzip.

```sh
git lfs install && git lfs pull
tools/fetch-godot.sh
tools/fetch-ovis.sh
bun install --cwd companion --frozen-lockfile
tools/godot.sh --headless --path game --import
tools/godot.sh --path game
```

Run the tests:

```sh
tools/check.sh all
tools/integration.sh acceptance
```

The acceptance run drives the real game against a fake Ovis host. See [CONTRIBUTING.md](CONTRIBUTING.md) before you open a pull request.

## Credits and license

Ovis World is MIT licensed, see [LICENSE](LICENSE). It uses:

- [Ovis](https://github.com/devswha/ovis) SDK, MIT
- [Godot Engine](https://godotengine.org) 4.8-stable, MIT
- [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono) v2.304, [OFL-1.1](game/core/terminal/OFL.txt)
- Ghostty terminal emulation through `@ovis/ghostty-wasm`, MIT
- [Pocket TTS](https://github.com/kyutai-labs/pocket-tts) by Kyutai, MIT. Its [model](https://huggingface.co/kyutai/pocket-tts-without-voice-cloning) is CC BY 4.0. Most voices are CC BY 4.0 or CC0, but the recordings behind **Cosette** and **Jean** are CC BY-NC 4.0, for non-commercial use only. See [each voice's source and license](assets/ATTRIBUTION.md#voices).

World doesn't include Pocket TTS, its model or its voices. Players who turn on voices download the files straight from Kyutai.
