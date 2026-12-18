# Optional offline dictation for Linux

The companion uses this Bun module for `transcribe_via: "offline"` (the default) and as the local option in `auto`. The module doesn't capture audio or send messages. The game records Ctrl+Shift+Space. The companion inserts only the final transcript into the same ready terminal, without Enter. Review the words in the agent prompt before pressing Enter. Don't log recordings or transcripts.

## Install once

From the repository root, run `companion/local-stt/install.sh` as your desktop user. You'll need Bash, curl, GNU coreutils, tar, gzip, CMake, Make and a C/C++ compiler. No sudo, account or API key is required. Only installation needs the network.

The installer checks both SHA-256 pins in `install.sh` before extraction or installation:

- [whisper.cpp v1.8.4](https://github.com/ggml-org/whisper.cpp/tree/v1.8.4), MIT. The installer builds the CPU CLI from the tagged source archive with the server and curl support disabled.
- [Multilingual ggml-base.bin](https://huggingface.co/ggerganov/whisper.cpp/blob/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base.bin), about 142 MiB. This is the whisper.cpp conversion of [OpenAI Whisper base](https://github.com/openai/whisper#license), MIT. The model pin is the file's Git LFS SHA-256, not the English-only `.en` model.

The CLI, its license and the model live in `~/.local/share/ovis-world/local-stt` or under `$XDG_DATA_HOME/ovis-world/local-stt` if set to an absolute path. Keep this directory private. Delete that directory to disable recognition. Remove the import and this source folder to remove the adapter entirely. No package or startup changes are needed.

## Caller contract

```ts
import { availableLocal, transcribeLocal } from "./companion/local-stt/index";
```

- `availableLocal(): boolean` checks for a local executable and readable, nonempty model without starting a process. It doesn't load or rehash the weights.
- `transcribeLocal(wav: Uint8Array, signal?: AbortSignal): Promise<string>` takes one finished RIFF/WAVE with a 16-byte PCM format chunk and one nonempty data chunk. Use mono, 16 kHz, signed little-endian PCM16. Maximum 60 seconds, 1,920,000 PCM bytes and 1,924,096 bytes total. Finalize the WAV lengths before calling. Extra metadata is stripped. Malformed or oversized input rejects with `Invalid local WAV`.
- Pass the caller's disconnect or cancel signal. A pre-aborted signal prevents launch. An in-flight abort kills the decoder and rejects with `AbortError`. Each call runs one CLI process, so cancel the previous call before replacing it. The process has a 60-second wall-clock timeout, independent of audio duration.
- The adapter pipes audio to stdin and returns a nonempty, whitespace-normalized transcript from stdout. It discards stderr and doesn't write audio or text files. Whisper detects the language, including English and Spanish, without translation. Short or noisy clips can produce incorrect text. Never treat a transcript as a command.
- Missing files reject with `Local transcription unavailable`. Decoder failure, timeout or empty output rejects with `Local transcription failed`. Keep manual typing available. There is no automatic network fallback.

## Verify

- `bun test ./companion/local-stt` runs deterministic tests with a temporary fake CLI and no model. The full-minute test compares the entire input by SHA-256.
- `bun companion/local-stt/smoke.ts` needs the installed model, `espeak-ng` and `ffmpeg` on PATH. It synthesizes English and Spanish in memory and checks distinct phrases at both ends of a 60-second WAV. It prints pass markers, not transcripts. Tested with Bun 1.4.5 and eSpeak NG 1.52.0.
