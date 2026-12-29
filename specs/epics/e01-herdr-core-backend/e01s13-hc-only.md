# e01s13 Run the companion and test suite without Ovis

```
STORY KEY: e01s13
TITLE:     Run the companion and test suite without Ovis
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      L
```

Accepted limits: No URL migration, Ovis compatibility or hosted STT. Offline STT retains its existing platform support. The release scripts and pins are removed in e01s14.

### 1. Business narrative [draft]

The hc path now covers every retained interaction. A stale URL, a test preload or a remote transcription choice must not leave an Ovis dependency behind. This is the cutover, not a second supported backend.

### 2. Value statement [draft]

As a player, I want World to use my existing hc session and keep recordings local even if an old configuration file exists.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

The companion launches with no Ovis tree, credentials or host. The game connects using its private bootstrap pipe and authenticated loopback WebSocket.

### 5. Main flow and business logic [draft]

1. Read connection and local voice settings from the existing config path. Only `ssh` can select another endpoint. No config selects the local socket or pipe.
2. Bind the single hc connection to the existing snapshot, patch, focus, seat, preview, hire, file, PR and voice handlers. Remove the old branches and temporary injection points that no longer serve a caller.
3. Transcribe with local STT when enabled. Keep Pocket TTS installation, playback, preview and cancellation. Neither recordings nor credentials go to a host.
4. On IPC disconnect abort outstanding work, drop streams and grants, stop local voice children and reap the optional SSH child. Never stop the player’s core.
5. Run the same user flows against a small fake hc. Run the isolated real-core suite separately.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. A legacy `url`, token variable, `local_owner`, `vps`, `auto` or `local-owner` setting survives. Ignore host settings; never open an HTTP connection or upload audio. Honor explicit `off`; otherwise use offline speech input.
6b. No local STT is installed. Show the local setup hint. Voice preview, Replay with installed voices and keyboard input remain available.
6c. No core answers, or the SSH target fails. Show the hc connection state, retry only that endpoint and keep IPC alive. Never fall through to a different core.
6d. The game switches worlds or the companion reconnects. No stale stream, pending send or finish transfers to the wrong desk.

### 7. Interface elements [draft]

Existing lift, voice setup and hire card. Remove Ovis URL, token, hosted speech and queue prompts. Keep the Ovis World name.

### 8. Domain model [draft]

Use World-owned event and row types. Retain `world.snapshot`, `world.patch`, revision and local seen semantics. No SDK records, fake sessions or host capabilities in the live graph.

### 9. Integrations and boundaries [draft]

- Local socket, named pipe or SSH to hc (perennial, direction: both).
- Existing IPC v1 loopback transport and local voice processes (perennial, direction: both).

### 10. Background processes [draft]

One connection lifecycle per game connection. Existing reconnect and idle timers are cancelled on abort. No transcript subscriptions or provider services.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

The existing `ovis-world/config.json` can set `ssh` and `transcribe_via` (`offline` by default, or `off`). No alternate host mode. Existing voice, theme, path and render settings are unchanged.

### 14. Quality attributes *NFR* [draft]

- Clean typecheck and tests without `companion/vendor/ovis`, the fork or an hc daemon. No host preload, fixture fetch, live session dependency or test-specific production transport.
- This slice exceeds the change target in deletions. Delete complete modules; cap authored replacement logic at 600 non-test lines. The retained features are already implemented.

### 15. Security and compliance *NFR* [draft]

- Preserve the `OVIS_WORLD_IPC 1` private line, loopback binding, one-use IPC token and process teardown. This socket is not an Ovis host route.
- Never pass legacy host credentials, paths, screen content or transcripts to logs. No utterance leaves the computer except the text the player explicitly sends.
- Test fixtures must set a dedicated socket and scratch config before spawning a companion. Refuse live tests without the isolation guard.

### 16. UX and accessibility *NFR* [draft]

Missing setup must name herdr-core or local speech input, not an unavailable host or a token.

### 17. Acceptance criteria [draft]

Scenario: Clean startup
  Given a companion installed without an Ovis checkout
  When  a game connects to fake hc
  Then  one authenticated IPC client sees the roster and can sit, type, stand and reconnect

Scenario: Legacy settings (6a)
  Given a config pointing to a recording HTTP sentinel and synthetic token
  When  the player dictates
  Then  only local STT runs and the sentinel receives zero requests

Scenario: No transcriber (6b)
  Given a computer without local STT
  When  the player opens Voices
  Then  the hint names local setup, never a host, and keyboard input still works

Scenario: SSH unavailable (6c)
  Given a configured but failing SSH endpoint and a reachable local fixture
  When  the companion retries
  Then  there are no local calls, false grants or repeated sends

Scenario: Switch and shut down (6d)
  Given a pending send and an active desk
  When  the game switches worlds and quits
  Then  no stale grants survive and all companion-owned processes and streams end

Scenario: No legacy contracts
  Given the final v1 goldens
  When  the suite checks retired frames and values
  Then  host-only values are rejected and the retained flow passes headlessly without any Ovis service

### 18. Out of scope [draft]

- Replacing IPC v1, rebranding the process or changing installation directories.
- Porting transcript fixtures, SDK behavior or the fork’s provider services.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/master/schema/README.md
- contracts/ipc/v1/README.md
- https://github.com/herdrdev/herdr-core/blob/master/docs/security.md

## Requirements

#### MODIFIED: Companion startup and teardown
**Before:** `main.ts` still selects the Ovis path for `url` and the tests rely on an Ovis preload.
**After:** Only hc is selected, with one local or SSH endpoint. The game and companion keep the private IPC handshake.

#### REMOVED: Hosted transcription and host-specific protocol
**Before:** Host STT options, remote credentials, transcript hints, queued hire results and Ovis server frames still exist.
**After:** (removed) Local speech and hc turn/roster events replace them. Delete the old routes and tests rather than emulating them.

#### REMOVED: SDK and fake Ovis host
**Before:** Type resolution, test setup and fake services depend on Ovis sources.
**After:** (removed) The only external terminal engine is the standalone licensed copy from e01s03. Tests use the hc wire protocol.

## Design

- `companion/src/main.ts`, `ipc/server.ts`, `ipc/hire.ts`, `ipc/dismiss.ts`, `terminal/focus.ts` and `model/index.ts`: collapse the migration branches. Use hc directly. Drop SDK-only `ServerMessage`/frame reduction, protocol re-exports, stale `observeAck`/receipt logic and transcript-only flags, not the World identity, authorization checks, offline state or key revocation they served. Use local request types for `file`, `prs` and preview. Keep `seen.share` strictly local.
- Delete `companion/src/ovis/` in full, including discovery, probe, extensions, pool, activity, preview, seen, submit and protocol. Remove the old `ipc/card.ts`, keep the hc card. Trim `voice/reply.ts` to the local player/preview. Keep `voice/stt.ts`, `engine.ts`, `install.ts`, speech data and mic cancellation. `voice/dictation.ts` needs only offline/off; move its small event type beside the consumer.
- Update `contracts/ipc/v1/{message.schema.json,golden.json,README.md}` with the actual hc behavior. Remove `desk.preview.changed`, `dictation_missing: host`, held/queued assignment values and their consumers in `desk_binder.gd`, `gaze_voice.gd`, `hire_card.gd` and `lift.gd`. Remove fork-only `review_requested` plumbing, retaining `full` for gh. Keep World frames for input, text, audio, images, local seen, files, status, boards and notifications. No IPC version bump.
- Replace the old host retry text in `game/core/arrival/lift.gd` and `game/xr/office.gd` with hc connection copy. Keep the distinction between game IPC readiness and backend availability. Check `game/tests/interaction/arrival.gd` and `game/tests/xr/startup/test_launch.gd` with disconnected and reconnected fixtures.
- Remove `@ovis/*` from `tsconfig.json`, postinstall, probe and fetch checks from `package.json`, unused SDK-only dependencies and their lock entries. `typecheck` runs `tsc --noEmit`. Remove the preload and stale globs in `bunfig.toml` and `test/verify-ovis.ts`. Remove generated vendor trees from the build and test graph. Discard only verified disposable generated copies, never an unrelated local checkout. Fresh installs create neither tree.
- Replace `test/fake-ovis` and `test/ovis` with the small fake and tests built in e01s01–10, not one fixture per former route. Move still-relevant refusal, identity, privacy, timing, model, terminal and shutdown cases to them. Retire host-only tests. Use a synthetic local transcriber and existing fake voice engine for scripted runs; no downloading a model. Keep `tools/check.sh` and `tools/integration.sh` modes pointed at retained tests. Drop the obsolete live SDK probe and `tools/observe.ts` callers in favor of the isolated exercises. Ensure `tools/hc-live.sh all` runs every case in a scratch session.

## Dependents and test gaps

- `companion/test/{connect.test.ts,boundaries.test.ts,model/replay.ts}`, `test/ipc` and `test/voice` import old types or spawn URL-configured clients. Enforce no SDK imports even in types. A local HTTP sentinel must prove a stale config cannot upload a recording.
- `test/acceptance/{desktop,frames,bench,scenarios,soak}.ts`, `test/lifecycle/run.ts`, `test/worlds/run.ts`, `test/terminal/present.ts` and `test/voice/*latency.ts` bypass some unit paths. Switch retained runners to fake hc and isolated profiles. The no-config case must never silently connect to a real core. Exercise focus, privacy, lost reply, cancellation and shutdown across process boundaries.
- `game/tests/link`, `game/tests/settings`, `game/tests/interaction`, `game/tests/presentation` and arrival fixtures need the final state strings and frame rules. No earlier check proves a clean runtime graph or the full isolated matrix.

## Steps

1. Use only local speech input and test old host settings with a sentinel → verify: `bun test --cwd companion test/voice/stt.test.ts test/hc/companion.test.ts`
2. Collapse runtime branches and retire host-only IPC values and UI → verify: `bun test --cwd companion test/hc test/ipc/schemas.test.ts test/ipc/server.test.ts && tools/godot-test.sh game/tests/link && tools/godot-test.sh game/tests/xr/startup && tools/integration.sh arrival`
3. Remove the SDK, stale preloads and fake host; port remaining test owners and enforce the import boundary → verify: `bun install --cwd companion --frozen-lockfile && bun test --cwd companion test/boundaries.test.ts && tools/check.sh companion`
4. Exercise shutdown, reconnect and world switching with fake hc → verify: `tools/integration.sh lifecycle && tools/integration.sh world-switch && tools/integration.sh desk-binding`
5. Run the headless acceptance and speech flow with isolated profiles → verify: `env -u QA_PHOTOS -u GAZE_SHOTS tools/integration.sh acceptance && tools/integration.sh speech-interrupt && env -u GAZE_SHOTS tools/integration.sh gaze-voice`
6. Run every isolated core case and both regression suites → verify: `tools/hc-live.sh all && bun run --cwd companion typecheck && bun test --cwd companion --parallel=6 && tools/godot-test.sh game/tests`

## Verification Script (Step-by-Step)

1. Use a temporary config pointing at a local HTTP sentinel. Start World with a fake hc socket and synthetic voice fixtures.
2. Sit, type, dictate, stand, replay and change floors. Check that only hc gets requests and the old server received nothing.
3. Disconnect hc, reconnect, switch worlds and quit. Verify that no local voice or SSH child remains, and the separately owned test core is still running.
