# Ovis World for macOS (Apple Silicon)

The release `ovis-world-<version>-macos-arm64.zip` runs on Apple Silicon Macs (arm64) only. Intel Macs aren't supported.

## Install

1. Unzip the archive. The `ovis-world-<version>` folder holds `Ovis World.app`, `VERSION`, `THIRD_PARTY_NOTICES.txt` and this file.
2. Move `Ovis World.app` to `Applications` if you like.
3. The build isn't signed or notarized, so macOS blocks it on first launch. Once you trust the download, clear its quarantine flag in Terminal:

   ```sh
   xattr -cr "/Applications/Ovis World.app"
   ```

4. Open **Ovis World**.

The app starts and stops its companion, `Contents/MacOS/ovis-world-companion`, itself. Bun, Godot and a terminal app aren't needed. `VERSION` lists the game and companion commits, and IPC version.

## Connect to herdr-core

Start [herdr-core 0.1.23](https://github.com/herdrdev/herdr-core/releases/tag/v0.1.23) before launching World. No World configuration is needed for a local core. For a remote core, create `~/Library/Application Support/ovis-world/config.json`:

```json
{ "ssh": "your-host" }
```

Use an OpenSSH host or alias with key or agent login. The remote shell must find `hc` on `PATH`. World never starts the core. Speech recognition runs only on this PC; without a local adapter, use keyboard input.

Only roaming **Talk (V)** and **Replay (R)** get spoken replies, when the voice engine is installed on this PC (in `~/Library/Application Support/ovis-world/voice`) and both Master and Voice are above zero. Seated dictation stays silent. Preview voices or set Voice to zero in **Settings → Voices**. Dictation and `config.json` work as on Linux. See [Connect the Reading Room](../linux/README.md#connect-the-reading-room) in the source repository.
