# Ovis World for Windows x86_64

The release `ovis-world-<version>-windows-x86_64.zip` runs on 64-bit Windows 10 and 11 on x86_64. Use a GPU driver with Vulkan or Direct3D 12 support.

## Install

1. Unzip the archive. The `ovis-world-<version>` folder holds `ovis-world.exe`, `ovis-world.pck`, `ovis-world-companion.exe`, `VERSION` and this file. Keep them together.
2. Run `ovis-world.exe`.
3. The build isn't signed, so SmartScreen may warn on first launch. Once you trust the download, choose **More info**, then **Run anyway**.

The game starts and stops `ovis-world-companion.exe` itself. Bun, Godot and a terminal app aren't needed. `VERSION` lists the game and companion commits, IPC version and Ovis pin.

## Connect to Ovis

Install Ovis on the machines whose agents you want to see, then run `ovis status` to check that it's running.

Create `%APPDATA%\ovis-world\config.json` with the trusted Ovis host:

```json
{ "url": "https://your-ovis-host:8443" }
```

If the host needs a token, add `"token_env": "OVIS_TOKEN"` (or `"OVIS_DEVICE_TOKEN"`) and set that user environment variable, for example with `setx OVIS_TOKEN …`, before you start the game. Don't put the token in the file. Without `config.json`, no Ovis host is contacted.

Only roaming **Talk (V)** and **Replay (R)** get spoken replies, when the voice engine is installed on this PC (in `%LOCALAPPDATA%\ovis-world\voice`) and both Master and Voice are above zero. Seated dictation stays silent. Preview voices or set Voice to zero in **Settings → Voices**. Dictation and `config.json` work as on Linux. See [Connect the Reading Room](../linux/README.md#connect-the-reading-room) in the source repository.
