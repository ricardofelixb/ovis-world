# Ovis World for Linux x86_64

From the repository root, build and install the current commit for your user:

```sh
tools/package-linux.sh --install
```

`tools/fetch-ovis.sh` fetches public upstream Ovis pinned in `tools/pins/ovis.lock`; pass `OVIS_SRC=/path/to/ovis` to build from a local checkout. `GODOT_BIN` defaults to this checkout's `tools/bin/godot-4.8-stable`. Install the official 4.8 stable Linux export templates in Godot's user data directory. Also install Git with Git LFS, Bun 1.4.5, Bash, GNU coreutils, tar, gzip and the installer's tools listed below. Run `git lfs pull` if assets are missing.

The build snapshots `HEAD`, checks the LFS bytes and Ovis tree, installs locked production dependencies and exports the Linux release in a temporary directory. Commit changes first. No Blender export is required. With `--install` alone, no archive is kept, and a commit that is already installed is switched to instead of rebuilt. Omit `--install` to build only an archive, or pass an output directory after it to install and keep one. The archive is `ovis-world-<commit>-linux-x86_64.tar.gz` in `$XDG_CACHE_HOME/ovis-world/packages`, by default `~/.cache/ovis-world/packages`. Pass an output directory as the last argument to change that location. A build that writes an archive never replaces an existing one.

Set `RELEASE_LABEL=<tag>` to name the archive `ovis-world-<tag>-linux-x86_64.tar.gz` instead. `tools/package-macos.sh` and `tools/package-windows.sh` build `ovis-world-<version>-macos-arm64.zip` and `ovis-world-<version>-windows-x86_64.zip` the same way, also on Linux x86_64, and take `--label <tag>`. They need the official macOS and Windows export templates and `zip`. Pushing a `v*` tag runs `.github/workflows/release.yml`, which builds all three with `SHA256SUMS.txt` and publishes a GitHub Release. Merging a Release Please pull request runs the same build through `.github/workflows/release-please.yml` and uploads the files to the release it creates.

## Install from the archive

Extract the trusted archive into an empty directory. Run `./install.sh` inside the extracted `ovis-world-<commit>` folder, including for a repeat install of the same version. No sudo or checkout required. Installation also uses GNU coreutils, diffutils and grep, `flock` from util-linux and Linux `/proc`.

Start **Ovis World** from the application menu or run `~/.local/bin/ovis-world`. Add `~/.local/bin` to your PATH if needed. `ovis-world --version` prints the game and companion commits, IPC version and Ovis pin. Other arguments go to Godot, for example `ovis-world --windowed`. Godot starts and stops the adjacent compiled companion. Neither Bun nor the Godot editor is required at runtime. Use a glibc system with a desktop session and a Vulkan driver for Forward Plus. The game opens in Meridian. Bun embeds the pinned Ghostty WASM in the compiled companion. No separate WASM download, terminal application or SDK installation is needed.

The installer uses `$XDG_DATA_HOME` or `~/.local/share`:

- `ovis-world/releases/<commit>` holds each immutable release. `ovis-world/current` switches atomically. Each install keeps the new release, the one `current` pointed to before and any that is still running, and deletes older ones. To switch back, run `ovis-world/releases/<commit>/install.sh`. Releases installed before this script was included need their original archive.
- `applications/ovis-world.desktop`, `icons/hicolor/scalable/apps/ovis-world.svg` and `~/.local/bin/ovis-world` point through `current`. Conflicting files stop installation. Nothing starts automatically.
- Settings, tokens and `ovis-world/local-stt` stay outside the release. The companion reads the existing `ovis-world/config.json` under `$XDG_CONFIG_HOME` or `~/.config` at runtime. Without it, no Ovis host is contacted.

## Connect the Reading Room

Set `url` in `ovis-world/config.json` to the trusted Ovis host. If required, set `token_env` to `OVIS_TOKEN` or `OVIS_DEVICE_TOKEN` and supply that variable in the launch environment. Don't put the token in the file. The board uses passive discovery. Sitting can share a finish receipt and requests keyboard control of the selected agent's existing PTY. World waits for a painted terminal, host permission, input readiness and receipts support. It never requests takeover or PTY resize. The terminal can be writable even without an SDK chat target. Check the foreground program, especially before Enter: an approval or a shell can receive your keys. After blur or a disconnect, verify the selection and press Enter to resume when prompted. See [play and controls](../../README.md#play-and-controls).

`transcribe_via` defaults to `offline`, which requires the [optional local adapter](../../companion/local-stt/README.md). Choose `off` to disable dictation, `vps` to use the configured host, or `local-owner` to use a separately configured loopback `local_owner` with its own `url` and optional `token_env`. `auto` permits uploading audio to the configured host and falling back to local transcription. None of these settings enables automatic submission. Dictation requires microphone access, a ready agent prompt without a pending question and host support for `terminal-insert`. Install offline recognition separately with `companion/local-stt/install.sh` from source. Seated typing and dictation never request speech. Only roaming **Talk (V)** and **Replay (R)** read verified replies aloud, when the voice engine is installed on this PC and both Master and Voice are above zero. The engine and its voices live in `$XDG_DATA_HOME/ovis-world/voice` (normally `~/.local/share/ovis-world/voice`). **Settings → Voices** lets you preview a fixed sample, pick favorites and mute replies by setting Voice to zero. See [native input](../../docs/live-desk.md#native-input) for terminal requirements and limitations.

## Verify

With `GODOT_BIN` (and optional `OVIS_SRC`), run `tools/tests/package-linux.sh`. It also needs Python 3, Linux `/proc` and `desktop-file-validate`. It installs only into temporary homes, checks collisions, upgrades and pruning, then launches the installed game headlessly with no Bun on PATH and verifies the companion stays connected and exits with the game. Separately, `tools/integration.sh terminal-focus` exercises the compiled Ghostty grid, native typing and release against an isolated fake host.
