# Optional offline dictation for Linux

The companion uses this Bun module for `transcribe_via: "offline"` (the default) and as the local option in `auto`. The module doesn't capture audio or send messages. The game records Ctrl+Shift+Space. The companion inserts only the final transcript into the same ready terminal, without Enter. Review the words in the agent prompt before pressing Enter. Don't log recordings or transcripts.

## Install once

From the repository root, run `companion/local-stt/install.sh` as your desktop user. You'll need Bash, curl, GNU coreutils, tar, gzip, CMake, Make and a C/C++ compiler. No sudo, account or API key is required. Only installation needs the network.

The installer checks both SHA-256 pins in `install.sh` before extraction or installation:

- [whisper.cpp v1.9.6](https://github.com/ggml-org/whisper.cpp/tree/v1.9.6), MIT. The installer builds `whisper-cli` and `whisper-server` from the tagged source archive with curl support disabled, enabling CUDA with CUDA graphs when an NVIDIA GPU and `nvcc` are present (falling back to CPU otherwise; set `OVIS_STT_CPU_ONLY=1` to force CPU).
- [Multilingual ggml-base.bin](https://huggingface.co/ggerganov/whisper.cpp/blob/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base.bin), about 142 MiB. This is the whisper.cpp conversion of [OpenAI Whisper base](https://github.com/openai/whisper#license), MIT. The model pin is the file's Git LFS SHA-256, not the English-only `.en` model.

The binaries, license and model live in `~/.local/share/ovis-world/local-stt` or under `$XDG_DATA_HOME/ovis-world/local-stt` if set to an absolute path. Keep this directory private. Delete that directory to disable recognition. Remove the import and this source folder to remove the adapter entirely. No package or startup changes are needed.

## Caller contract

```ts
import { availableLocal, transcribeLocal } from "./companion/local-stt/index";
```

- `availableLocal(): boolean` checks for a local executable (`whisper-server` or `whisper-cli`) and readable, nonempty model without starting a process. It doesn't load or rehash the weights.
- `wakeLocal(): void` warms `whisper-server` in memory ahead of a recording when installed; `stopLocal(): Promise<void>` stops it.
- `transcribeLocal(wav: Uint8Array, signal?: AbortSignal): Promise<string>` takes one finished RIFF/WAVE with a 16-byte PCM format chunk and one nonempty data chunk. Use mono, 16 kHz, signed little-endian PCM16. Maximum 300 seconds (5 minutes), 9,600,000 PCM bytes and 9,604,096 bytes total. Finalize the WAV lengths before calling. Extra metadata is stripped. Malformed or oversized input rejects with `Invalid local WAV`.
- Pass the caller's disconnect or cancel signal. A pre-aborted signal prevents launch. An in-flight abort cancels the request (or kills the CLI decoder) and rejects with `AbortError`. Each call has a 180-second wall-clock timeout, independent of audio duration.
- When `whisper-server` is installed, the adapter keeps one warm process bound to a Unix domain socket inside a private mode-0700 directory (idle-stopped after 10 minutes and tied to the parent process), sends WAV bytes in memory over that socket without temp files, bounds startup to 5 seconds, and falls back to `whisper-cli` (with parallel CPU threads) within the 180-second call budget if `whisper-server` isn't installed or fails to start. It discards stderr and doesn't write audio or text files. Whisper detects the language, including English and Spanish, without translation. Short or noisy clips can produce incorrect text. Never treat a transcript as a command.
- Missing files reject with `Local transcription unavailable`. Decoder failure, timeout or empty output rejects with `Local transcription failed`. Keep manual typing available. There is no automatic network fallback.

## Verify

- `bun test ./companion/local-stt` runs deterministic tests with a temporary fake CLI and no model. The full-clip test compares the entire input by SHA-256.
- `bun companion/local-stt/smoke.ts` needs the installed model, `espeak-ng` and `ffmpeg` on PATH. It synthesizes English and Spanish in memory and checks distinct phrases at both ends of a 300-second WAV. It prints pass markers, not transcripts. Tested with Bun 1.4.5 and eSpeak NG 1.52.0.
