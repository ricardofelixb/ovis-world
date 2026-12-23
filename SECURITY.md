# Security

## Supported versions

Only the latest release gets security fixes. Update before you report a bug.

## Report a vulnerability

Report it privately through [GitHub Security Advisories](../../security/advisories/new). Don't open a public issue. Say what an attacker can do, the version you tested, and the steps to reproduce it.

## What Ovis World can do

- The companion talks only to the Ovis host set in your `config.json`. Without that file it contacts no host.
- Sitting at a desk sends your keys to the agent's live terminal. An approval prompt or a shell can receive them.
- Dismissing an agent closes its pane on the host.
- Helpers are read-only. You can watch them but not type into them.
- Dictation sends audio to your Ovis host only when you choose a host transcription mode. The default transcribes on your machine.
- Only roaming Talk (V) and Replay (R) read verified agent text aloud, with a voice engine that runs on your PC. No text or audio leaves it for speech. V reads the agent’s first text after your message while it works, then its final message. R reads the last text the agent wrote, including progress updates. When the engine is installed and both Master and Voice are above zero, they can read private text aloud, including credentials omitted from desk previews. Set Voice to zero before recording to keep replies silent. Seated typing and dictation never request speech. Voice previews read a fixed sample sentence.
- While it speaks, and for ten minutes after, the voice engine listens on a random port of `127.0.0.1` without a password. Other programs on your PC could ask it to speak. They can't read what World asked for.
- Checking for updates in settings queries GitHub Releases only when you click Check for updates.
- Ovis World collects no telemetry.

Bugs in the Ovis SDK or host belong in the [Ovis repository](https://github.com/devswha/ovis).
