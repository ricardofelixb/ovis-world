# Ovis World for macOS (Apple Silicon)

The release `ovis-world-<version>-macos-arm64.zip` runs on Apple Silicon Macs (arm64) only. Intel Macs aren't supported.

## Install

1. Unzip the archive. The `ovis-world-<version>` folder holds `Ovis World.app`, `VERSION` and this file.
2. Move `Ovis World.app` to `Applications` if you like.
3. The build isn't signed or notarized, so macOS blocks it on first launch. Once you trust the download, clear its quarantine flag in Terminal:

   ```sh
   xattr -cr "/Applications/Ovis World.app"
   ```

4. Open **Ovis World**.

The app starts and stops its companion, `Contents/MacOS/ovis-world-companion`, itself. Bun, Godot and a terminal app aren't needed. `VERSION` lists the game and companion commits, IPC version and Ovis pin.

## Connect to Ovis

Install Ovis on the machines whose agents you want to see, then run `ovis status` to check that it's running.

Create `~/Library/Application Support/ovis-world/config.json` with the trusted Ovis host:

```json
{ "url": "https://your-ovis-host:8443" }
```

If the host needs a token, add `"token_env": "OVIS_TOKEN"` (or `"OVIS_DEVICE_TOKEN"`) and set that variable in the app's environment, for example with `launchctl setenv OVIS_TOKEN …` before you open it. Don't put the token in the file. Without `config.json`, no Ovis host is contacted.

Only roaming **Talk (V)** and **Replay (R)** get spoken replies, when the voice engine is installed on this PC (in `~/Library/Application Support/ovis-world/voice`) and both Master and Voice are above zero. Seated dictation stays silent. Preview voices or set Voice to zero in **Settings → Voices**. Dictation and `config.json` work as on Linux. See [Connect the Reading Room](../linux/README.md#connect-the-reading-room) in the source repository.
