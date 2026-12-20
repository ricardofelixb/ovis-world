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
- When spoken replies are on, World sends the full, unfiltered final answer to the connected Ovis host's speech service. It can read private text aloud, including credentials omitted from desk previews. Turn speech off with Ctrl+Shift+S or in Settings → Voices.
- Checking for updates in settings queries GitHub Releases only when you click Check for updates.
- Ovis World collects no telemetry.

Bugs in the Ovis SDK or host belong in the [Ovis repository](https://github.com/devswha/ovis).
