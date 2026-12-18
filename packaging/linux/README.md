# Ovis World for Linux x86_64

From the repository root, build and install the current commit for your user:

```sh
OVIS_SRC="$HOME/Projects/forks/ovis" GODOT_BIN="$HOME/Projects/ovis-world/tools/bin/godot-4.8-stable" tools/package-linux.sh --install
```

Use a local Ovis clone containing the commit in `tools/pins/ovis.lock`. With no `OVIS_SRC`, the existing fetcher needs access to the private repository. `GODOT_BIN` defaults to this checkout's `tools/bin/godot-4.8-stable`. Install the official 4.8 stable Linux export templates in Godot's user data directory. Also install Git with Git LFS, Bun 1.4.5, Bash, GNU coreutils, tar and gzip. Run `git lfs pull` if assets are missing.

The build snapshots `HEAD`, checks the LFS bytes and Ovis tree, installs locked production dependencies and exports the Linux release in a temporary directory. Commit changes first. No Blender export is required. Omit `--install` to build only. The archive is `ovis-world-<commit>-linux-x86_64.tar.gz` in `$XDG_CACHE_HOME/ovis-world/packages`, by default `~/.cache/ovis-world/packages`. Pass an output directory as the last argument to change that location. Existing archives are never replaced.

## Install from the archive

Extract the trusted archive into an empty directory. Run `./install.sh` inside the extracted `ovis-world-<commit>` folder, including for a repeat install of the same version. No sudo or checkout required. Installation also uses GNU diffutils and grep.

Start **Ovis World** from the application menu or run `~/.local/bin/ovis-world`. Add `~/.local/bin` to your PATH if needed. `ovis-world --version` prints the game and companion commits, IPC version and Ovis pin. Other arguments go to Godot, for example `ovis-world --windowed`. Godot starts and stops the adjacent compiled companion. Neither Bun nor the Godot editor is required at runtime. Use a glibc system with a desktop session and a Vulkan driver for Forward Plus. The game opens in Meridian. The companion loads the Ghostty terminal engine. No separate terminal application is needed.

The installer uses `$XDG_DATA_HOME` or `~/.local/share`:

- `ovis-world/releases/<commit>` holds each immutable release. `ovis-world/current` switches atomically. Earlier releases stay available. To switch back, rerun the earlier archive's installer.
- `applications/ovis-world.desktop`, `icons/hicolor/scalable/apps/ovis-world.svg` and `~/.local/bin/ovis-world` point through `current`. Conflicting files stop installation. Nothing starts automatically.
- Settings, tokens and `ovis-world/local-stt` stay outside the release. The companion reads the existing `ovis-world/config.json` under `$XDG_CONFIG_HOME` or `~/.config` at runtime. Without it, no Ovis host is contacted.

## Connect the Reading Room

Set `url` in `ovis-world/config.json` to the trusted Ovis host. If required, set `token_env` to `OVIS_TOKEN` or `OVIS_DEVICE_TOKEN` and supply that variable in the launch environment. Don't put the token in the file. The board uses passive discovery. Focusing a desk can mark a finish as seen. Sitting requests input only if the host permits it. After a disconnect, sit again rather than assuming the old prompt is still active.

`transcribe_via` defaults to `offline`, which requires the [optional local adapter](../../companion/local-stt/README.md). Choose `off` to disable dictation, `vps` to use the configured host, or `local-owner` to use a separately configured loopback `local_owner` with its own `url` and optional `token_env`. `auto` permits uploading audio to the configured host and falling back to local transcription. None of these settings enables automatic submission. See [native input](../../docs/live-desk.md#native-input) for terminal requirements and limitations.

## Verify

With the same `OVIS_SRC` and `GODOT_BIN`, run `tools/tests/package-linux.sh`. It also needs Python 3, Linux `/proc` and `desktop-file-validate`. It installs only into temporary homes, checks collisions and upgrades, then launches the installed game headlessly with no Bun on PATH and verifies the companion stays connected and exits with the game.
