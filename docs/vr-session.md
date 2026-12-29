# Quest on Linux

## Enter and leave VR

Ovis World starts on desktop. On Linux x86-64, install matching versions of [WiVRn](https://wivrn.github.io/) on your PC and Quest (26.11 or compatible). Use the native dashboard or Flatpak in the same desktop session as the game. The PC needs `busctl`, a working session bus and a WiVRn OpenXR runtime that loads outside the sandbox. Flatpak also needs PipeWire. Keep your [herdr-core connection](../README.md#install) set up.

1. Open **Settings → Enter VR**. World checks WiVRn and opens its dashboard if the server isn't already running. Leave Settings open. **Cancel** or closing Settings stops the attempt without closing WiVRn.
2. Open WiVRn on the Quest and connect to your saved PC. The first time, enable pairing in the PC dashboard and follow WiVRn's pairing prompts. If WiVRn is already connected, World proceeds automatically.
3. Put on the headset. The game switches windows to start stereo rendering and reconnects to your live office in the Meridian lift. There is no play timer. If your desktop asks for focus, select the new game window.
4. To leave, pinch your left thumb and middle finger, then point at **Exit VR** and pinch your right thumb and index finger. With controllers, press **Y** and use the right trigger instead. Disconnecting the headset also returns you to desktop. World reopens your saved world with your desktop controls and FPS limit. Choose **Enter VR** again whenever you're ready.

If pairing times out, finish it in WiVRn and retry. If startup fails, check the dashboard, confirm that the headset is connected and retry from Settings. A missing runtime or dependency needs repair on the PC. World doesn't change your system's default OpenXR runtime or save a VR startup preference.

## Separate diagnostic launcher

The commands below are for diagnostics only. They need the pinned Godot build, Bun, headless sway, and a running WiVRn server with a connected headset. Select WiVRn as the Linux OpenXR runtime (or set `XR_RUNTIME_JSON` to its installed manifest). Use the same local user session as WiVRn, with `XDG_RUNTIME_DIR` set and PulseAudio or `pipewire-pulse` running. Prefer an Ethernet-connected host and a nearby Wi-Fi access point. Check the headset's audio routing before trying voice.

From the repository root:

```sh
bash tools/vr-session.sh --dry-run --path vr-desk
bash tools/vr-session.sh --dry-run --path vr-arrival --minutes 10
```

Dry runs show the engine arguments and cues. They neither probe the runtime nor open Godot. With a compatible game build and a wearer present, remove `--dry-run` and use a fresh `--output <name>` (lowercase letters, digits and hyphens). The default is `current`; the launcher refuses to reuse a directory. `vr-desk` is a synthetic desk and does not need herdr-core or the companion. Read similar glyphs while still and while leaning, then exit normally. `vr-arrival` needs a disposable office and one preconfigured companion on the game's existing path. Runs shorter than 10 minutes are diagnostics only.

The launcher runs Godot with Wayland, XR on and Mobile rendering, through `tools/headless-wayland.sh` with `OVIS_HEADLESS_WAYLAND=required`. It fails rather than using the desktop. Only the local WiVRn and audio sockets are linked into the private compositor runtime directory; the desktop Wayland socket and X11 display are not passed through. This is display isolation, not a security sandbox. The tool does not record the screen or microphone, save game stdout/stderr, change runtime settings, or operate the companion.

## Quest controls

### Using your hands

Set both controllers down and show your open hands. Once WiVRn supplies tracked hands and both controller poses drop out, the lift shows **Hold left pinch**. To switch back, pick up both controllers with the sticks and buttons released. Changing input cancels pending gestures.

A pinch means touching your thumb to your index finger unless the hint says **middle**. Aim along your hand, from wrist to index knuckle.

| Action | Gesture |
| --- | --- |
| Leave the lift | Walk out within your play area, or hold a left pinch briefly and release to step onto the floor. |
| Teleport | Hold a left pinch to preview a landing, aim and release on a valid spot. |
| Open or close controls | Pinch your left thumb and middle finger. Aim with your right hand and pinch to select a setting, floor or **Exit VR**. |
| Walk smoothly | In controls, select **Teleport** to switch to **Smooth**. Close controls, pinch on the left and push your hand forward to walk where you look. Release to stop. Reduced motion keeps teleport on. |
| Read | Point at a desk or open laptop and pinch on the right. Pinch again to leave. While reading, a fresh left pinch requests drive permission. |
| Talk or dictate | Choose **Allow headset mic** in controls first. Aim at an agent, or wait for **Drive ready** while reading. Hold your right thumb and middle finger together to record. Release to review a message or insert a draft. |
| Confirm or cancel | Point and pinch on the right over **Send** or **Enter** to submit. Pinch left thumb and middle finger to cancel. An inserted draft stays in the terminal. |

### Using controllers

Wait for the lift doors to open and release both controllers' buttons and sticks. You stay in the cab until you walk out, push the left stick forward to step out, or choose a destination. The offline `vr-desk` fixture has no office controls.

| To… | Use… |
| --- | --- |
| Leave VR | Press Y, aim at **Exit VR** and press the right trigger. This also works while the companion reconnects. |
| Teleport | Push the left stick forward and aim with the left controller. Release on a valid landing. B cancels. |
| Turn | Flick the right stick left or right. Center it before the next turn. |
| Visit the previous / next agent | Squeeze the left / right grip. Click the right stick for the next alert. |
| Change floors | Aim at the lift’s floor panel and press the right trigger, or open **Y → Floors**. Point and trigger on the floor name. B cancels before the move. |
| Change comfort settings | Press Y. Point with the right controller and trigger to switch 30°/45° snaps, toggle smooth walking, recalibrate seated or standing height, or return to the last valid position. Reduced motion keeps teleport on. These changes last only for the session. |
| Read a terminal | Aim at an occupied desk or an open lounge laptop and press the right trigger. Press again to enlarge or put away the reading panel. Move the left stick to scroll, click it to follow the cursor, and flick the right stick up/down to zoom. B leaves the desk. |
| Replay or stop a reply | While roaming, aim at an agent and press X. Press X again or B to stop. Stopping playback does not recall a sent message. |

### Voice and terminal safety

The mic starts off. To use voice, allow the headset mic in WiVRn and choose **Y → Allow headset mic** in the office. Use **Y → Disable mic** to revoke permission. The game switches playback to WiVRn and restores your previous output on exit. It leaves Godot’s input device alone.

For voice, run PipeWire with `pipewire-pulse` in the same session as WiVRn. The launcher shares the `pipewire-0` socket. Capture needs `/usr/bin/pw-dump`, `/usr/bin/pw-record` (with `--sample-count`), `/usr/bin/env`, `/usr/bin/stdbuf` and the stock client configuration in `/usr/share/pipewire`. Check that WiVRn publishes both `wivrn.source` and `wivrn.sink`. If either is missing, reconnect the headset and retry **Allow headset mic**.

Holding A starts a local PipeWire take pinned to the headset source’s serial number. It never falls back to the desktop microphone. A lost or changed route discards the take. You can travel and read without recording.

- **While roaming:** aim at the named agent and hold A. Check the **MIC** countdown and name. Release A to review, then point at **Send** and press the right trigger once. B discards an unsent take.
- **While reading:** press the left trigger to request drive permission. Wait for **Drive ready**. Hold A to dictate. Releasing A sends the audio for transcription and inserts a draft; it does not submit the line. Inspect the terminal, then point and press the right trigger on **Enter** only if you intend to submit the current line. B leaves an inserted draft in the terminal.

Losing tracking, opening a menu, or leaving the target cancels pending input. Release held controls before trying again. There is no virtual keyboard.

### Game integration contract

Use a game build that implements `--vr-path vr-desk` and `--vr-path vr-arrival` after the argument separator. Those paths must be explicit XR paths; do not change the canonical desktop startup. The game must emit these standalone, newline-terminated stdout lines:

- `OVIS_VR_ROUTE ready` once, only with a valid XR session and the route ready for the wearer: the desk fixture is visible, or the lift arrival and delayed first presentation are complete. Do not print it just because the process started.
- `OVIS_VR_ROUTE interrupted` on loss of XR readiness, session stop, or route abort. Cancellation and terminal input safety are the game's responsibility. Do not forward headset inputs as desktop keystrokes.

The launcher waits up to two minutes for readiness. For arrival, it starts the host monotonic timer at that marker and stops the isolated process at the deadline. An early exit, abort (`Ctrl-C`), or explicit interruption does not complete the timed route. Use the per-run ID printed by the launcher (`OVIS_VR_RUN_ID` in the game process) to associate the capture with the same run.

| Time | Workload |
| --- | --- |
| 0–2 min | Lift arrival, explore by turning and leaning, check scale and lighting. |
| 2–4 min | Teleport, snap-turn and visit another floor. |
| 4–7 min | Follow an agent if it moves seats. Focus, read, scroll and zoom at a desk and at the lounge laptop. |
| 7–10 min | With harmless test content, confirm or cancel voice actions, interrupt and replay, check dictation without accidental submission, and return to the lift. |

Try both seated and standing calibration. Exercise disconnect and recovery separately so the timed interval stays intact. Stop for discomfort or lost tracking. A clock completing is not proof the wearer performed the route.

## Import evidence

`review/out/vr/<name>/run.json` records the run ID, build commit, worktree cleanliness, route, actual host cue times, elapsed time and status. Keep this ignored directory local. Do not collect or include terminal text, identities, session URLs, screenshots, speech or mic recordings, tracking, raw logs, device IDs, network names, IPs or credentials.

[WiVRn feedback](https://github.com/WiVRn/WiVRn/blob/master/common/wivrn_packets.h) includes `frame_index`, `stream_index` and `times_displayed`. Check the installed revision: the [client assigns `predictedDisplayTime` to `displayed`](https://github.com/WiVRn/WiVRn/blob/master/client/scenes/stream.cpp). That does not prove panel presentation. The [WiVRn profiling capture](https://github.com/WiVRn/WiVRn/blob/master/docs/profiling.md), Godot frame times and a headset's 90 Hz setting also do not prove delivery. This tool does not ship a headset collector or assume a stock exporter. Use a version-verified headset/compositor measurement that identifies actual presentations and their associated WiVRn frame IDs; otherwise report delivery as `unverified`.

```sh
bash tools/vr-session.sh --import review/out/vr/current /path/to/sanitized-trace.json
# Without a trace, print an unverified summary without writing evidence:
bash tools/vr-session.sh --import review/out/vr/current
```

Import writes `trace.json` and `summary.json` privately without overwriting. An import can succeed even if delivery fails; check `delivery`. The summary reports source semantics, a breakdown by phase, worst second, repeats, reprojections, measured misses, incomplete stream groups, unknown slots, cadence violations, fresh-interval p50/p95/p99, and refresh drift. Optional app frame-time statistics are separate. Arrival diagnostics use the requested duration for phase boundaries and cadence but cannot qualify for approval. All 54,000 slots must show fresh frames at nominal 90 Hz over the 600-second route; the check allows 1,000 ppm absolute refresh drift and requires observations within half a slot of measured cadence. It also requires a clean build, an uninterrupted full-length host route and a Quest 3 over Wi-Fi. A repeat or measured miss fails; missing observations cannot pass.

### Sanitized trace JSON, schema 1

One JSON object, maximum 24 MiB. No extra keys. Use finite numbers; indices, IDs and nanoseconds are safe integers. Required fields:

| Fields | Values |
| --- | --- |
| `schema`, `runId`, `build` | `1`, then exact values from `run.json`. |
| `source`, `timing` | `headset-present` / `actual`; `wivrn-feedback` / `predicted`; or `synthetic` / `actual` or `predicted`. Predicted and synthetic traces cannot qualify. |
| `captureVersion`, `runtimeVersion`, `clientVersion`, `gpu`, `driver`, `encoder`, `codec` | Sanitized version or model labels, 1–48 characters, alphanumeric first then alphanumeric, `.`, `_`, `+`, `-`. `captureVersion` identifies the capture implementation and version, not a file path. |
| `headset`, `transport`, `interrupted` | `quest-3` or `other`; `wifi`, `wired`, or `unknown`; boolean. |
| `refreshHz`, `bitrateMbps`, `linkMbps` | Nominal headset Hz (integer 1–240), measured stream bitrate and link rate in Mbps (positive, at most 10,000 and 100,000, respectively). |
| `eyeWidth`, `eyeHeight`, `accessPoint` | Per-eye pixels, each an integer 1–16,384. Anonymous `ap-` plus one to three digits, or `unknown`. Never use an SSID. |
| `endNs`, `streams`, `slots` | End of the capture window relative to its start in the headset clock (1–660,000,000,000 ns); 1–32 distinct required stream IDs (0–255); and the observation tuples below. |

Optional `appFrameMs` holds up to 300,000 positive application-side frame durations in milliseconds (each at most 600,000). Do not use them as headset timings.

Each slot is `[index, timeNs, outcome, [[streamId, frameIndex], ...]]`. Align slot 0 and its clock origin to the same readiness boundary as the host route. For actual timing, use the observed headset refresh slot and monotonic timestamp, not a sequence reconstructed from frame arrivals or a predicted clock. Preserve index and time gaps; indices and times must strictly increase, with indices below `requestedSeconds * refreshHz` and times below `endNs`. For an untimed `vr-desk` diagnostic import, the reference window remains 600 seconds. Do not interpolate or renumber after gaps. Leave unobserved slots out. A measured `missed` slot has no stream rows; other actual outcomes are `new`, `repeat` and `reprojected`. Predicted observations use `unknown`. List all required streams for that encoding setup, not just whichever arrived. A `new` slot is only fresh if every required stream carries the same frame ID and it is newer than the previous fresh frame. Identical duplicate rows do not add frames; conflicting IDs for a stream in a slot are invalid. Each slot can contain at most 256 stream rows. Do not splice captures or change setup mid-run.

## Wearer approval

Only the person who wore the headset may write `approval.yaml` in the run directory. Write it only after inspecting the same run's actual capture and confirming the route and experience. The tools verify files and consistency, not the origin of an external trace, the wearer's identity or what they experienced. No hardware verdict is implied by synthetic tests.

Use `reviewer: { name: "<wearer's local name>" }`, `reviewer_kind: human`, `evidence_kind: local-live-test`, `kind: experience`, `verdict: approved`, `suite: vr-arrival`, `graybox: false`, `build` from `run.json`, and nonempty sanitized `notes`. In `checklist`, require each of `route`, `scale`, `seated`, `standing`, `motion`, `lighting`, `reading`, `microphone`, `confirmation`, `spatial_sound`, `interruption`, and `frame_delivery` to be `true`. Under `evidence` list exactly three `{ path, sha256 }` mappings for `run.json`, `trace.json`, and `summary.json`, using repository-relative paths and the SHA-256 hex digests of the saved files (`sha256sum`).

```sh
tools/review-check.sh review/out/vr/current/approval.yaml
bun tools/review/vr-acceptance.ts review/out/vr/current/approval.yaml
```

The dedicated check also recomputes delivery from the run and trace. Do not turn a failed or unverified run into an approval. Change one variable and repeat the full route when ready.
