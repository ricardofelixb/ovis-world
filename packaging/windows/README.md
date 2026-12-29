# Ovis World for Windows x86_64

The release `ovis-world-<version>-windows-x86_64.zip` runs on 64-bit Windows 10 and 11 on x86_64. Use a GPU driver with Vulkan or Direct3D 12 support.

## Install

1. Unzip the archive. The `ovis-world-<version>` folder holds `ovis-world.exe`, `ovis-world.pck`, `ovis-world-companion.exe`, `VERSION`, `THIRD_PARTY_NOTICES.txt` and this file. Keep them together.
2. Run `ovis-world.exe`.
3. The build isn't signed, so SmartScreen may warn on first launch. Once you trust the download, choose **More info**, then **Run anyway**.

The game starts and stops `ovis-world-companion.exe` itself. Bun, Godot and a terminal app aren't needed. `VERSION` lists the game and companion commits, and IPC version.

## Connect to herdr-core

Start [herdr-core 0.1.23](https://github.com/herdrdev/herdr-core/releases/tag/v0.1.23) before launching World. No World configuration is needed for a local core. For a remote core, create `%APPDATA%\ovis-world\config.json`:

```json
{ "ssh": "your-host" }
```

Use an OpenSSH host or alias with key or agent login. The remote shell must find `hc` on `PATH`. World never starts the core. Speech recognition runs only on this PC; without a local adapter, use keyboard input.

Only roaming **Talk (V)** and **Replay (R)** get spoken replies, when the voice engine is installed on this PC (in `%LOCALAPPDATA%\ovis-world\voice`) and both Master and Voice are above zero. Seated dictation stays silent. Preview voices or set Voice to zero in **Settings → Voices**. Dictation and `config.json` work as on Linux. See [Connect the Reading Room](../linux/README.md#connect-the-reading-room) in the source repository.
