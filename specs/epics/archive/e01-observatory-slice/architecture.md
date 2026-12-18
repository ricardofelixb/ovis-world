# Ovis World architecture (e01 baseline)

Verified against the Ovis fork at /home/ricardo/Projects/forks/ovis, HEAD a422cfa0d057a4aef741eca3bcd45bafc8513ee2
(rechecked 2026-12-17 20:44). The first impact map was taken at f346826873a3. The diff since then adds delegations,
browser panels, `targetRefusal` on sessions rows and `task-receipts`/`task-lookup`, and it leaves watch, voice, speech and
the prompt contracts unchanged. Line references below are at a422cfa0d.

Correction (update #4, 2026-12-18): apps/host/core/server-core.ts:155 sets
`watchable: () => capabilities().attach === "pty-cli"`, so an Ovis on herdr-core (`hc`) does not advertise `watch`.
The terminal view therefore uses an observe-role attach (§5) and never requires `watch`.

## 1. Ownership and boundaries

```
 Omarchy (render PC)                                   vps (Ovis hub)                 machines
 ┌─────────────────────────────┐   loopback WS v1    ┌──────────────┐   Ovis links   ┌───────────┐
 │ Godot 4.8 game  (game/)     │◄──────────────────►│              │◄─────────────►│ herdr-core│
 │  worlds/ meridian, testbench│   JSON + binary     │  Ovis host   │                │ terminals │
 │  core/ link, model mirror,  │                     │  SDK/WS/HTTP │                │ agents    │
 │        interaction, xr      │                     └──────▲───────┘                └───────────┘
 │  platform/ (OS-specific)    │                            │ @ovis/sdk (pinned commit)
 │        ▲ spawns, owns life  │                            │ URL from local config; token optional
 │ Bun companion (companion/)  ├────────────────────────────┘
 │  ovis/ (only SDK importer)  │
 │  model/ terminal/ voice/    │
 │  ipc/ platform/             │
 └─────────────────────────────┘
```

- **herdr-core** owns terminals, agents, launches, recovery and backends. Ovis World never talks to `hc` and never
  discovers machines itself.
- **Ovis on vps** owns aggregation, sessions, identity verification, permissions, prompts, voice transcription, speech
  and the "seen" mark. World only consumes them, and every action goes through the SDK or a documented host route.
- **The companion** (Bun/TypeScript) is the only process that speaks Ovis. It turns Ovis state into the world model,
  parses observed terminal bytes with the pinned `@ovis/ghostty-wasm`, and performs the only three writes e01 allows:
  a confirmed targeted send, a speech request and the seen share.
- **The game** (Godot, typed GDScript) owns rendering, worlds, interaction, audio, XR and the user's choices. It holds a
  read-only mirror of the world model and asks the companion for actions. It never holds Ovis credentials.

## 2. Repository layout (created in e01s01)

```
game/                  Godot project (project.godot)
  core/                link (IPC client), mirror (world model), interaction, presentation, settings
  worlds/meridian/     first world scenes, materials, lighting
  worlds/testbench/    minimal world for automated tests and contract checks
  xr/                  reserved for the archived VR story e01s21 (empty in the active slice)
  platform/            OS-specific spawning, paths, audio device notes
  tests/               headless GDScript tests (in-repo runner, no addon)
companion/             Bun/TS companion
  src/ovis/            the only modules that import @ovis/*
  src/model/ src/terminal/ src/voice/ src/ipc/ src/platform/
  test/                bun tests, fake Ovis host, scenarios
contracts/ipc/v1/      JSON Schemas for IPC messages + golden examples
contracts/scenarios/   scripted Ovis scenarios shared by companion and game tests
art/                   .blend sources (LFS), art/pipeline/*.py, art/budgets.yaml
assets/PROVENANCE.yaml every third-party file: source, author, licence, sha256
review/                shot suites, baselines, approvals/*.yaml (hash-bound, honestly labelled agent records)
tools/                 project scripts: check.sh, godot.sh, godot-test.sh, shots.sh, perf.sh, review-check.sh,
                       assets-check.sh, portability-check.sh, latency-trace.sh, legibility.sh,
                       fetch-godot.sh, fetch-ovis.sh
tools/pins/            godot.lock, ovis.lock (url/commit + sha256)
docs/adr/              decisions
```

The repo's `scripts/` is a symlink the Bigpowers runner owns (to the bigpowers package scripts, excluded in
`.git/info/exclude`). Project scripts therefore live in `tools/`, never in `scripts/`. Anything written under
`scripts/` would land inside the installed Bigpowers package.

## 3. Dependency and release strategy

| Dependency | Strategy | Tag |
|---|---|---|
| Godot 4.8-stable (official Linux x86_64 binary + export templates) | `tools/pins/godot.lock` (url, sha256), `tools/fetch-godot.sh` into `tools/bin/` (gitignored). The Arch repo has 4.7.2, so it can't be used | [OK] |
| Blender (Arch `blender` 5.3.0) | system package, version recorded in `art/pipeline/blender.version`, checked by the export script | [OK] |
| git-lfs 3.8.1 (Arch) | system package, `.gitattributes` lists binary art | [OK] |
| @ovis/sdk, @ovis/protocol, @ovis/crypto, @ovis/ghostty-wasm (private, 0.0.0, MIT) | **pinned sparse fetch** of ricardofelixb/ovis at the commit in `tools/pins/ovis.lock` into `companion/vendor/ovis/` (gitignored), mapped through tsconfig `paths`. Nothing is copied into this repo. Only `companion/src/ovis/` imports it. A contract test runs the companion's fake host against the pinned protocol types | [OK] |
| @noble/hashes 2.5.0 (and @noble/ciphers, @noble/curves, base64-js, tweetnacl if the closure pulls them) | exact versions in companion/package.json, matching the pinned fork's lockfile | [OK] |
| Godot XR Tools 4.6.0 (MIT) | **archived with e01s21, not a dependency of the active slice.** On resumption it sits behind `game/xr/` adapters only; 4.8 compatibility is unproven, so e01s21 tests it first and a thin in-house teleport/snap-turn replaces it on failure | [SUS] |
| WiVRn (GPLv3, AUR `wivrn-dashboard`) + Quest client | **archived with e01s21.** External runtime, never linked or bundled | [OK] |
| Offline speech-to-text: `companion/local-stt/index.ts` (`transcribeLocal(wav, signal?)`, `availableLocal()`), free, supplied by a parallel job in this repo | consumed only behind `companion/src/voice/stt.ts`; used when Ovis transcription is unconfigured or refused. Not present at planning, so tests use a double | [SUS] |
| Ovis voice transcription (`/api/voice/transcribe`) | optional; used when the configured Ovis grants it (owner-only today, X3) | [OK] |
| Fonts: JetBrains Mono (OFL 1.1) for terminals, Inter (OFL 1.1) for cards | in `assets/PROVENANCE.yaml` | [OK] |
| Textures/HDRIs: Poly Haven, ambientCG (CC0) | provenance-tracked, budget-checked | [OK] |
| Sounds: Freesound CC0 only, plus original recordings | provenance-tracked | [OK] |

Release (first target Omarchy Linux x86_64): a Godot export (`--export-release "Linux"`) plus the companion built as a
single executable (`bun build --compile`, with ghostty-vt.wasm embedded) placed beside it. One tarball, one version,
`ovis-world --version` prints the game, companion, IPC and pinned Ovis commit. Windows/macOS presets exist from e01s07
and build in CI-style checks. Their packaging and hardware validation are a later epic.

**Connection.** The Ovis URL comes only from local user config (`<user config dir>/ovis-world/config.json`, never
committed). Auth is optional through the SDK: no token works for reads over Ricardo's authorized Tailscale network, and a
token named in config (`OVIS_TOKEN` or `OVIS_DEVICE_TOKEN`) is passed to `createNativeClient` when present. A refusal is
shown in-world, never worked around.

**Compatibility with the running Ovis.** The companion checks `features` and the host version on connect (it never
requires `watch`),
and the pinned commit records which Ovis release it was tested against. A missing feature gives a clear in-world
"Ovis on vps needs updating" state, never a workaround.

## 4. IPC v1 (game ⇄ companion)

- The transport is a loopback WebSocket on 127.0.0.1 with a random port and a 256-bit one-time token. No Unix sockets or
  named pipes, so it is the same on Windows and macOS. Godot spawns the companion (`game/platform/`), which prints
  `OVIS_WORLD_IPC 1 <port> <token>` as its first stdout line, and Godot connects with `WebSocketPeer`.
- Framing: JSON text messages `{v:1, type, id?, ...}` with schemas in `contracts/ipc/v1/`. Binary frames carry audio
  only, with a 16-byte header (stream id, sequence, format).
- Hello: `hello {protocol:"ovis-world-ipc", major:1, minor, game_version}` gets `welcome {...}` or
  `incompatible {need}`. A major change means a new directory `contracts/ipc/v2/`.
- Downstream messages: `world.snapshot`, `world.patch` (versioned model with `rev`), `desk.terminal.grid` /
  `desk.terminal.rows` (cell diffs), `voice.transcript`, `voice.reply.text`, `speech.chunk` (binary), `action.result`,
  `link.state`.
- Upstream messages: `focus.set {agent_key|null}` (drives which pane is observed), `voice.clip` (binary WAV),
  `send.confirmed {agent_key, target_binding, text, confirm_id}`, `speech.stop`, `seen.share {agent_key, finish}`,
  `bye`.
- Liveness: a 1 s heartbeat both ways. The companion exits 5 s after the game's socket is gone. The game shows
  "reconnecting" and respawns the companion after 3 s.

## 5. Identity and safety model (from docs/sdk-sessions.md and D-0011)

- **Agent key** = `machineId` + confirmed conversation (`target` non-null). The desk follows the key across runtime
  moves (docs/runtime-move.md reopens agents in new panes). Without a confirmed target, the key is `machineId` +
  `paneId` and the desk is labelled **Terminal**: it shows the live terminal and status, and all writes are disabled with
  the host's `targetRefusal.message` shown.
- **Every write is targeted.** A send always carries the row's `target`. A send without a target is never made, because
  it addresses whoever occupies the pane now. On `pending_target_changed`, `session_target_unsupported` or a binding
  change, the confirm card is withdrawn and nothing is retried.
- **Explicit confirm.** A send happens only after the user sees the exact final text on a card at the desk and presses
  Send (mouse click or key on the card; a VR trigger adapter is part of archived e01s21). Voice never sends by itself.
- **Uncertain outcome.** If the result is uncertain (timeout, socket drop mid-send, `outcome_unknown`), the card shows
  "Outcome unknown, look at the terminal" and the desk keeps showing the pane. There is never an automatic retry.
- **Prompts.** e01 shows the actual prompt card read-only with "Answer in Ovis". Answering with `prompt_id` and an
  explicit confirm is e02.
- **No resize, no input takeover.** The terminal is shown through an observe-role attach (packages/protocol/socket-frames.ts
  header :12–45): send `role {mode:"observe"}`, wait for `role-ack`, then `attach {pane_id, cols, rows, flow_control:"ack"}`;
  adopt `pane-geometry`; send `pty-ack {stream_id, offset}` only after the bytes are parsed; `detach` on blur or leaving
  focus. On reconnect the role is re-sent and acknowledged before re-attaching. A 4008 slow-consumer close gets one
  explicit reopen. The host answers input/keys/resize from an observer with `read_only` and never resizes the shared
  pty for it (apps/host/api.contract.test.ts:3483). World sends no input, keys, resize, `keep_size` or interact attach.
- **Mirroring.** Every state comes from Ovis events, so changes made in web, TUI or phone show up in World, and
  World's sends appear there.
- **Privacy.** Terminal bytes, transcripts and audio are held in memory only and are never logged or written to disk.
  Logs carry ids and sizes only. Review screenshots use scenario fixtures, never live sessions. The mic is captured
  only while push-to-talk is held, with a visible and audible indicator.
- **Closing the game.** `bye`: detach all, drop pending clips and cards unsent, close sockets, exit. Agents keep
  working. Nothing in Ovis or herdr-core is stopped.

## 6. Shared interaction (desktop now, VR-ready)

`game/core/interaction/` defines `Interactable` (hover, focus, activate, grab-free) and `Pointer` sources (mouse ray; later
gaze-free controller ray, hand ray). The active slice ships only the mouse/keyboard adapters. Keeping pointer and
locomotion as adapters costs nothing extra on desktop, so the archived VR story e01s21 can add controller and hand
adapters without touching the interactions. No active story depends on VR. Cards
(confirm, prompt, settings) are 3D panels in world space on both platforms, so there is one UI.

## 7. Worlds are interchangeable

A world is a scene tree that implements `WorldContract` (game/core/world_contract.gd): named anchors `arrival`,
`desk_slot_*`, `board`, `rack`, `sound_zone_*` and `shot_*` cameras, plus a time/weather receiver. The companion and the
mirror never know which world is loaded. Switching worlds swaps scenes and keeps the link, mirror, focus and live
sessions. `testbench` is the second world from day one, used by tests, so the contract is exercised, not speculative.

## 8. Test layers

| Layer | Tool | Live agents? |
|---|---|---|
| Companion unit + model | `bun test`, fake Ovis host, `contracts/scenarios` | no |
| IPC contract | golden JSON validated by both sides | no |
| Game logic | headless Godot runner `tools/godot-test.sh` | no |
| Game ↔ companion integration | game + companion + fake host, scripted scenario | no |
| Visual | fixed-view shots `tools/shots.sh` + diffs + agent inspection records | no (fixtures) |
| Performance | `tools/perf.sh` benchmark path, frame-time CSV | no |
| Live smoke | agent-run probe against the configured Ovis, read-only first; writes only to a scratch session | yes, agent-run |
| Headset | archived with e01s21: wireless WiVRn over Wi-Fi 6, recorded by the person wearing it | yes, manual (not in the active slice) |

## 9. Cross-repo prerequisites (flagged, not changed here)

| Id | Repo | Need | Needed by | Workaround in e01 |
|---|---|---|---|---|
| X1 | ovis | A versioned, consumable SDK/protocol/ghostty-wasm package or release tag | release hygiene | pinned sparse fetch by commit |
| X2 | ovis | A public SDK helper for an observe-role attach with flow-control acks (today no SDK API covers it) | e01s15 | companion opens `OvisChannel`, sets role observe, waits for role-ack and sends the documented attach/pty-ack/detach frames |
| X3 | ovis | Paired drive devices allowed on `POST /api/voice/transcribe` and `POST /api/seen` (owner-only today: apps/host/routes/dispatch-table.contract.test.ts:272–273 and :255) | e01s18, e01s14 | offline speech through companion/local-stt, or the local Omarchy Ovis owner loopback when configured. A refused seen share is a no-op, as `shareSeen` already treats 403/404 |
| X4 | ovis | Two-way voice for non-Pi agents (streaming partial transcripts, barge-in, turn events). The `/ws/pi-voice` call is Pi-only | e04 | e01 uses clip dictation + speech |
| X5 | ovis | `task-lookup` exposed in the SDK (the frame exists in packages/protocol/socket-frames.ts at a422cfa0d) | e01s18 | read the conversation and show "outcome unknown" |
| X6 | ovis | Docs on observer geometry adoption (`pane-geometry`) on herdr-core hosts | e01s15 | adopt `pane-geometry`, measured against the fake host and live, read-only |
| X7 | vps/ops | Optional: a free STT server configured in Ovis voice settings (`voice_not_configured` 409 otherwise) | e01s18 | not needed: offline speech through companion/local-stt |
| X8 | ovis | Move the species/provider pet mapping (Pet.tsx:29 speciesOf, piPets.tsx PROVIDER_PETS) into @ovis/protocol so clients share it | e01s03 | a small mirrored table with a test against the pinned fork files |

## 10. VR status: archived

Ricardo parked VR on 2026-12-18 (update #3). Everything VR (OpenXR, Godot XR Tools, WiVRn, the Mobile renderer
configuration for PCVR, wireless Quest over Wi-Fi 6, the sustained 90 FPS delivered goal and headset validation) is
preserved in `archived/e01s21-vr-wireless-quest.md` with its own tasks file, outside the active sequence and outside the
consistency checker's view. No active story has a VR dependency, test or release gate. Desktop architecture choices
that happen to keep VR cheap later (true-scale geometry, world-space cards, pointer adapters, one asset set) stay because
they're good desktop decisions on their own.
