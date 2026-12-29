# Security

## Supported versions

Only the latest release gets security fixes. Update before you report a bug.

## Report a vulnerability

Report it privately through [GitHub Security Advisories](../../security/advisories/new). Don't open a public issue. Say what an attacker can do, the version you tested, and the steps to reproduce it.

## What Ovis World can do

- The companion uses a local herdr-core socket or runs `hc connect` over the OpenSSH host or alias you configured. SSH uses your usual keys or agent and host-key checks, without prompts. Only select a core you trust. The other network actions are the voice download and update check below.
- Sitting at a desk sends your keys to the agent's live terminal. An approval prompt or a shell can receive them.
- Dismissing an agent closes its pane on the host.
- Helpers are read-only. You can watch them but not type into them.
- Only a click on **Turn on voices** or **Try again** in **Settings → Voices** downloads the voice engine, model and voices, about 360 MB, from Kyutai's GitHub release and Hugging Face repository. World checks each file's size and SHA-256 before using it and keeps them in the `voice` folder of its data folder. **Remove voices** deletes that folder and nothing else. An empty `voice.lock` file beside it stays, which keeps two open Worlds from changing the folder at once.
- Talk and dictation transcribe on this PC or stay off. Recordings never go to the core or a hosted transcriber. Only the resulting text goes to the selected agent when you send or insert it.
- Only roaming Talk (V) and Replay (R) read verified agent text aloud, with a voice engine that runs on your PC. No text or audio leaves it for speech. V reads the agent’s first text after your message while it works, then its final message. R reads the last text the agent wrote, including progress updates. When voices are installed and both Master and Voice are above zero, they can read private text aloud, including credentials omitted from desk previews. Set Voice to zero before recording to keep replies silent. Seated typing and dictation never request speech. Voice previews read a fixed sample sentence.
- While it speaks, and for ten minutes after, the voice engine listens on a random port of `127.0.0.1` without a password. Other programs on your PC could ask it to make speech.
- Checking for updates in settings queries GitHub Releases only when you click Check for updates.
- Ovis World collects no telemetry.

Bugs in the core itself belong in the [herdr-core repository](https://github.com/herdrdev/herdr-core).
