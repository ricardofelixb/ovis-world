# Desktop link handoff

`Session` (s05) owns **one** launcher, outside the replaceable world scene. Add it on desktop startup, not during scene validation or unrelated headless tests:

```gdscript
const Launcher = preload("res://platform/companion_launcher.gd")
var launcher := Launcher.new()
var link := launcher.link

func _ready() -> void:
    add_child(launcher)
```

- Source checkout: after `tools/fetch-ovis.sh` and `bun install --cwd companion --frozen-lockfile`, start the desktop project with `tools/godot.sh --path game` once the Session hook above is installed. The editor binary runs `bun --cwd <companion> src/main.ts`. Do not start the companion from a terminal or record its stdout: the private bootstrap pipe carries the one-use token.
- Export: place `ovis-world-companion` (`.exe` on Windows) next to the game executable. The launcher uses the same pipe and handshake as the editor.
- Synthetic Linux check: `tools/integration.sh lifecycle` owns its own launcher, isolated config and fake host. It loads Test Bench when present, exercises a live patch and restart, then tests both exit paths. No user config or running Ovis is required.
- Backend discovery: the companion reads `ovis-world/config.json` under the user config directory (`$XDG_CONFIG_HOME` or `~/.config` on Linux). With no `url`, it looks for a running herdr-core on this machine, or on an OpenSSH host or alias set in `ssh` (key or agent login required; the remote shell must find `hc` on `PATH`). World never starts the core. With `url`, it uses Ovis instead; optionally set `token_env` to `OVIS_TOKEN` or `OVIS_DEVICE_TOKEN`. Discovery uses passive lists and events only. It does not attach a terminal or submit actions.

## Hire on a vacant desk

After `welcome`, send `hire.options` on demand. Match `hire.catalog` by `id`. Pick a workspace and agent from the same machine. An empty catalog may include `error` of `denied` or `unavailable`. Catalogs do not change focus or the world mirror.

To pick a folder for a new workspace on a machine offered in the current catalog, send `hire.directories` with `machine_id` and an optional `path` (omitted or empty lists home). Match `hire.directory_list` by `id`. Directory listings do not consume the current catalog and may include `error` of `denied`, `unavailable` or `not_found`. On hc, catalog discovery and folder browsing need `sh` on the selected machine, and a listing returns at most 500 folders.

Send `hire.create` (into an existing workspace) or `hire.create_workspace` (with `cwd`; the folder names the room) once per confirmation. Use a fresh string `id` for each request on this link, including options and directory listings. IDs use 1 to 128 ASCII letters, digits, `_`, `.`, `:` or `-`. Keep one hire request in flight. Each confirmation consumes the current catalog. Fetch new options before the next confirmation. Repeated IDs and malformed IDs are ignored. After 4,096 distinct hire requests the link refuses further hires rather than forgetting prior IDs. Omit `first_message` unless it contains text. The limit is 20,000 UTF-16 units. Tab and line breaks are allowed, other terminal controls are not.

Match `hire.result` by `id`. `started` confirms the machine, workspace, agent kind and bare pane ID. Wait for discovery to identify the live agent. hc uses the `herdr.space` label to place an agent in an existing Herdr space; World does not modify the layout. `failed` means the agent did not start. `denied` means permission or request rejection, `unavailable` means the choice is no longer available or the companion is busy. `unknown` or link loss may mean the terminal started. Check the desk before hiring again. Never retry or replay.

For a requested message, hc waits up to 60 seconds for a ready agent and reports `sent` when the send is confirmed. `queued` and `held` are Ovis statuses, not confirmation of delivery. `failed` means the assignment could not be delivered; it does not undo a successful start. `unknown` means delivery could not be confirmed. Check the desk rather than resending.

## Dismiss a live lead agent

After explicit operator confirmation, send `agent.dismiss` naming a fresh `id`, `agent_key`, `machine_id`, `pane_id` and `terminal_id`. IDs use 1 to 128 ASCII letters, digits, `_`, `.`, `:` or `-`. Keep one dismiss request in flight. Repeated IDs and malformed IDs are ignored. After 4,096 distinct dismiss requests the link refuses further dismisses rather than forgetting prior IDs. Only a live, non-helper lead on a live, connected, driveable machine may be dismissed, verified against the backend right before closing. On hc, verify the address and creation timestamp with `terminal.get` before `terminal.kill`.

Match `agent.dismiss.result` by `id`. `closed` confirms the pane closed and immediately removes the matching `(agent_key, machine_id, pane_id, terminal_id)` from the world model without an away ghost. `denied` means permission or request rejection, `unavailable` means the occupant changed, is no longer live, is a helper or the companion is busy, `failed` means the host rejected the close, and `unknown` or link loss means the close could not be confirmed. Check the terminal before acting again. Never retry or replay.

## Subscription usage

Send `usage.read` with a fresh `id` (same ID rules as dismiss) to read the plan limits of the subscriptions signed in on the companion's PC. Read on demand, never on a timer. Match `usage.report` by `id`. Overlapping reads share one host request. The companion gives up after 20 s, so treat a reply missing after 25 s as lost and read again when needed. Repeated IDs and malformed IDs are ignored.

An empty `plans` may include `error` of `denied` or `unavailable`, which also covers Ovis hosts without the route. Otherwise it means no subscription is signed in. Each plan has:

- `provider`: the Ovis provider ID, such as `claude`. The same provider appears once per account.
- `plan`: optional plan name as the provider states it.
- `problem`: present when the reading is missing or old. `expired` needs a new sign-in, `rate_limited`, `failed` and `locked` are failed reads, and `stale` is another tool's record that it stopped updating. `windows` then holds the last numbers, if any.
- `age_ms`: optional age of the reading when the report was sent.
- `windows`: the plan's limits, tightest first. `kind` is `session`, `day`, `week` or `month`. `scope` names the models a limit covers and is absent for a plan-wide limit. `used_percent` is 0 to 100. `resets_in_ms` counts from when the report arrives, and 0 means the limit has already restarted. It is absent when the provider doesn't say.

Times are relative, so the host and game clocks don't need to agree. Reports never carry the account, its key or the PC a reading came from. Accounts signed in only on another PC are not included.

## Pull request boards

Send `prs.watch` with the rooms on the current floor (up to three `machine_id` and `workspace_id` pairs) whenever they change and after each `welcome`. Send `paused: true` while the window is unfocused or the host is disconnected, and an empty `rooms` when no office is shown. Errors back off, and arriving or ending a pause reads at once if a refresh is due.

With herdr-core, the companion runs plain `gh` in one checkout on each visible, unpaused room's machine. It lists up to 500 open PRs every 2 minutes, with at most four background reads and a 20-second timeout per command. It reads a card separately only to check the state of one that disappeared from the visible list, or to get details when the player picks it up. `ahead` is ignored.

With an Ovis host, the overview refreshes every 2 minutes. Each card that could be ready is read every 5 minutes or when its checks, review or draft state change, four at a time and from the top of each board. A card the player picks up doesn't wait for a free place. `ahead` optionally names up to 16 connected PCs of the other floors. Each is read once, after the current floor has settled; a failed one is left for the visit.

`prs.board` replaces one room's whole board. It arrives after every accepted `prs.watch` once the room's PC has been read, and then only when something changes. Ignore one for a room no longer in view.

- `cards`: up to 8, in display order. The order holds while a round of reads runs, so lamps change in place first. `id` is opaque and stable for this pull request. `title` is plain text up to 120 characters.
- `state`: `ready` (GitHub would merge it now and no check is running or failed), `blocked` (checks failed, changes requested or conflicts), `waiting` (anything else open, including conflicts not read yet), `draft`, or `merged` for 3 minutes after a merge seen in this room. A card leaves the list when it is closed, when its stamp runs out or when others take its place. A merged card keeps its slot until its stamp runs out.
- `reason`: why a card is `blocked` (`checks_failed`, `conflicts` or `changes_requested`) or `waiting` (`checks` or `review`). Absent when GitHub gives none, or the card's own read hasn't told yet.
- `review_requested`: on a non-draft open card on this PC, the fork host's pull list places it under reviews requested from the signed-in user. These sort right after `ready`.
- `full`: the room's `gh` can supply a description, size and age when the card is picked up. An Ovis host offers this only on some forks, for their own PC and the repositories their accounts list.
- `more`: open pull requests remaining after the current page.
- `page` and `pages`: 0-based page index and total pages when the room has more than one page of 8 cards. Each room in `prs.watch` may include `page` (0-based, up to 64) to view later pages.
- `stale`: on a card, its last read failed. On the board, the last overview failed and the cards are the last known ones. An empty stale board means the pull requests couldn't be read, not that there are none.
- `notice`: `gh_missing` or `gh_signed_out` on the room's PC.

A pull request missing from the overview is read on its own before it is stamped or removed. Boards never carry the repository, branch, author or URL.

When the player picks up a card, send `prs.open` with a fresh `id` (same ID rules as dismiss), the room, the card's `id` as `card_id`, and `full: true` if the card had it, so that the open card can take its final shape at once. When it starts back, send `prs.close` with that `id`, which ends its reads. A new `prs.open` replaces the last one. The companion answers only for a card it put on that room's board, and tells the game nothing about any other.

Each `prs.detail` replaces the last one for its `id`. The first comes at once with what is known, the next as reads arrive and whenever the pull request changes while the card is held. A read younger than five minutes is reused. Reads are given up on after 25 s. Ignore frames for another `id`.

- `reading`: a read is still running. `failed`: one failed, and the frame holds what is known.
- `url`: always `https://github.com/`. Check it again before opening it.
- `author`, `head`, `base`, `review`, `checks`: supplied by `gh` or the Ovis host. `review` is absent when the repository asks for none. `checks` counts what passed, failed or is running, with up to four failing `names`.
- `threads` and `review_threads`: Ovis only. `threads` counts unresolved threads, and `review_threads` holds up to six sanitized entries (`path`, optional `line`, optional `author`, plain-text `body` up to 300 characters, optional `comments` count when greater than 1). Plain `gh` boards omit `review_requested` and their details omit both thread fields.
- `body`, `additions`, `deletions`, changed `files` and `opened_at` (epoch milliseconds): only after an open with `full`. `body` is plain text up to 6,000 characters with line breaks, and empty when there is no description.

Any field but `id` can be absent. Leave its row out.

## Desk preview

When the world opens, queue one `desk.preview.read` for every eligible lead on every floor, independent of camera, distance or floor. Send at most four reads in total every 1 s, each with a fresh `id` (same ID rules as dismiss) and a lead's `agent_key`, first in, first out, with one queue slot per lead. A pending Finished toast dispatches its queued lead immediately on the next poll tick without waiting for the regular batch window. The toast and its completion cue wait for that read at most 3.5 s, then show without a reply. Skip the seated desk. Walking, travel and an unchanged roster send nothing, and there is no idle polling. A read unanswered after 12 s is retried once.

Queue another read for a lead only on activity: a roster change to its status, revision, finish, plan, snippet, context or background tasks, or a `desk.preview.changed {agent_key}` hint. Metadata and repaint ticks (revision, plan, snippet, context, background tasks) never cancel an in-flight read or invalidate a completed finish reply. The companion sends that hint when Ovis reports `conversation-changed` or `conversation-delta` on a detached `conversation-watch` (feature `conversation-watch-detached`, at most 32 per machine connection), and wakes any waiting finish-flush retry immediately. The hint carries no content and is coalesced over 250 ms; after a reconnect, each watched lead gets one. Hosts without the feature, or readers that emit neither event, refresh on roster changes only.

Match `desk.preview` by `id` and `agent_key`. Discard pending reads and clear the action on turn or status changes. Pending reads and actions expire after 12 s without a refresh.

The companion verifies the passive roster and pane before and after reading (skipping the post-read check on an HTTP `304 Not Modified` ETag cache hit). It calls the Ovis SDK's conversation endpoint (`prompts=2`) with `If-None-Match` even without a send target, for any live non-background agent harness. On a `done` finish whose transcript has not flushed its final answer yet, the companion retries briefly (waking on `conversation-changed`) within the read timeout before replying. Native history must match the agent's transcript format and, for an unbound pane, identify the conversation. Only a verified Codex pane with an empty `scrollback` response marked `not_found` or `no_reader` can use one visible-screen read of the last exchange. Failed or ambiguous reads do not authorize fallback. Previews never attach, focus, send input, mark seen or persist content.

- `prompt`: optional, up to 200 characters from the user prompt that started the displayed reply's exchange (or the latest prompt when no reply exists yet), filtered by the same prose safety rules as `text`.
- `text`: up to 520 characters from the latest eligible assistant reply across the two exchanges. Native previews join consecutive prose paragraphs, skipping standalone links and indented code lines. The preview checks each paragraph before clipping and stops before fenced or indented code blocks, PEM headers, known token prefixes or URLs with embedded credentials. Paths and inline URLs are allowed. Keep the displayed reply in memory, keyed by lead, without a time limit for the same conversation, including on other floors, or awaiting a refresh. Clear it when a resting lead starts working. Otherwise only nonempty text or `work` replaces it.
- `final`: optional `true` only on a verified done pane when `text` comes from the last assistant part after the latest prompt (final answer or no phase), or the last message of the complete idle Codex exchange. Never infer this from retained text, commentary, or a fallback past an empty, failed or filtered answer. Only a matching finish may show it in the large toast, and only on first presentation; a later `final` never fills or restarts a visible toast.
- `command`: current exchange only. Empty clears the action. Otherwise show an allowlisted prefix (`git diff`, `bun test`), a fixed label (`Read file`, `Edit file`, `Search files`, `Web search`) or a call or command count. Never show arguments, output or reasoning. Clients that show `work` ignore it.
- `work`: present only while a lead is `working` or `blocked` and its current turn is readable. `prompt` and `text` then belong to that turn alone and replace the displayed ones even when empty, so an older reply never sits under a new request. A turn started by a background result keeps the last prompt a person typed. If the transcript still ends at a finished exchange older than the status, a working lead gets no `prompt`, an empty `text` and no steps until its new request is written.
  - `steps`: up to three different recent steps, oldest first, each up to 80 characters: a tool action with a file's name and folder (`Editing ui/menu.gd`), a command in plain words (`Running tests`), an unlisted program or tool's name, or the agent's own description of a command. Steps pass the same safety rules as `text`. Never send command arguments, search terms, output or reasoning.
  - `since`: optional start of the turn in epoch milliseconds, corrected to the companion's clock when the host reports its own. Without it, use the lead's status time.
- `conversation`: optional, process-local comparison tag (64 hex characters) for identified native history. Never expose the history ID. A tag change, including appearance or disappearance, invalidates the previous reply. Clear previews on occupant, session (`previewStamp`), terminal or link changes, refusal or offline status.

## Files

Only a player's click on a file link sends `file.open`, with a fresh uint32 `stream_id` shared with the voice counter, the focused `agent_key` and the link's `path`, which is absolute or relative to the pane's folder and may be a bare name. It has no `..` segment, and a link's line stays in the game. The companion accepts it only for the focused terminal, looks the file up on that agent's own PC and in its pane, and answers `file.info` with the resolved absolute `path`, which `file.read` then reads, `name`, `size`, `kind` and `mime`. `kind` is `image`, `video`, `audio`, `pdf`, `text` or `binary`. With herdr-core, the companion resolves the name in the terminal's foreground folder (falling back to its starting folder), searches tracked files of that Git checkout for a missing bare name, and inspects at most 512 bytes before sending `file.info`.

If the game can show that type, send `file.read` once. The contents arrive as binary `file.chunk` packets: four little-endian uint32 words `[1, stream_id, seq, 5]`, then the bytes. `seq` counts from 0. Join them in order until `file.end`, which has no `error` when the file is complete. The companion currently sends one packet of up to 4 MiB and refuses larger files, before the read or during it.

`file.end` with an `error` can come at any point and is final: `not_found`, `denied` (a watch-only device or a protected folder), `too_large`, `offline`, `timeout`, `ambiguous` or `failed`. Only `ambiguous` carries `candidates`: the 1 to 10 absolute paths that share the name. The game sends a new `file.open` with the one the player picks. Each step gets 20 s.

Send `file.close` when the player leaves before the end, which cancels the read. A new `file.open` replaces the last one. Ignore frames for another `stream_id`. The companion never logs or stores contents.

## Focused terminal

`focus.set` starts observation. A deliberate sit sends one `terminal.begin` for the focused `agent_key`, with `cols` and `rows` together when a panel or fullscreen grid is available. They use the same limits as `terminal.resize`. A reader without a 2D panel omits both and uses the observed grid. Only a ready `terminal.state` grants a fresh `input_id`. Never persist that ID or reuse it after loss, a switch or reconnect. `terminal.end` releases input without blurring. `focus.set` with null detaches. In either mode `terminal.scroll.lines` is positive for older history, negative for newer and zero for bottom.

Each `terminal.key` names the agent and current grant. Send a named key or a Ctrl/Alt physical ASCII key with empty `text`, otherwise printable Unicode with empty `key`. Never buffer or replay keys. Terminal keys don't request speech.

Every live machine has `speech: true`, and its live agents `capabilities.speak: true`, while the voice engine is installed on this PC. Both change when it is installed or removed. The Ovis host plays no part in speech. Seated input and dictation never request reply audio.

The companion sends `voices.status` after the first snapshot and whenever it changes, at most four times a second while installing. `state` is `unsupported`, `absent`, `installing` or `installed`. `received` and `total` are bytes, and `total` is the full download size in every state (0 when unsupported). `error` says why the last install failed (`network`, `checksum`, `disk-full` or `failed`) or that removing did (`remove-failed`). `dictation_missing` is absent when speech to text works, otherwise `local` (not installed on this PC), `host` (not set up in Ovis) or `off` (`transcribe_via` is `off`).

Send `voices.install`, `voices.cancel` or `voices.remove` with only `v` and `type`. Send `voices.install` only from a player's click, since it downloads about 360 MB. Losing the game connection cancels it. If another World on this PC is already installing, this one stays `installing` with 0 `received` until that ends, then uses its files or downloads them itself. Removing meanwhile gives `remove-failed`. `voices.remove` deletes the `voice` folder without asking, so confirm first.

`speech.preview` names a voice and a `confirm_id` but needs no seat, grant or live machine. Without the engine it gets a final frame with an `error`. It plays a fixed sample without captions using `speech.preview.audio` metadata. Send `speech.stop` with only `v` and `type` to cancel the preview. Both previews and roaming replies use PCM format 2, in order after their sentence header and before the matching final frame.

Each `terminal.wheel` names the agent and current grant with a non-zero `delta` in `[-20, 20]`, 0-based `col`/`row`, and modifier booleans. When the focused TUI advertises `mouse` or `alternate` on `desk.terminal.grid`/`desk.terminal.rows`, the companion encodes native mouse wheel or alternate-scroll input; otherwise it falls back to local scrollback.

`desk.terminal.grid` carries optional `fixed: true` when the host reports fixed pane geometry. Without it, a drivable overlay uses its requested display pitch even when the incoming grid has different dimensions. The companion sends a new full grid when fixed sizing changes, even if the dimensions stay the same. This field is for display only; the companion still verifies input and never forwards resize requests to a fixed pane.

`desk.terminal.grid` and `desk.terminal.rows` optionally carry `images`, the complete list of Kitty placements sorted by `(layer, z)`. Each tuple is `[image_key, layer, z, col_x, row_y, cell_w, cell_h, src_x, src_y, src_w, src_h]`. Layers 0, 1 and 2 draw below cell backgrounds, below text and above text respectively. Destination coordinates use fractional cells (10 × 20 reference pixels) and can be negative after scrolling. Source rectangles use pixels. An omitted list means empty on a grid and unchanged on a patch. `images: []` clears placements. An image-only patch has `rows: []`.

Before a placement first references a key, the companion sends a binary `terminal.image` packet (at most 6 MiB). Its seven little-endian uint32 words are `[1, image_key, 0, 3, width, height, codec]`, followed by `width × height × 4` RGBA8 bytes, raw (0) or zlib-compressed (1). Each dimension is 1–4096. Discard textures no longer referenced after replacing placements or clearing the terminal.

`links` on a grid or a row holds `[start, end, url]` for a web address and `[start, end, path, "file"]` for a file on the agent's PC, with a fifth element for the line named after it (`a.ts:12`, `a.ts:12:4` or `a.ts#L12`). Its span covers that suffix. The fourth element is the target's type. Without one the target is always `http` or `https`. Never pass a file target to the system. An unknown type is not a link.

For a clipboard image send `image.begin` with `agent_key`, `input_id` and a fresh uint32 `clip_id` shared with the voice counter. Follow with one binary `image.paste`: four little-endian uint32 words `[1, clip_id, 0, 4]` then up to 16 MiB of PNG starting with `89 50 4E 47 0D 0A 1A 0A`. On window blur send `image.cancel` with that ID since the grant survives blur. An empty `image.end.error` confirms insertion of `@path ` on the pane's machine, never submission. Check the prompt on failure. Do not retry automatically.

At recording start send `voice.begin` with `agent_key`, `input_id` and a fresh uint32 `clip_id`. Send one binary `voice.clip` with that stream ID, sequence 0, format 1 and up to 300 seconds (5 minutes) of mono 16 kHz PCM16 WAV, or `voice.cancel`. No transcript frame is returned. For seated dictation, empty `voice.end.error` confirms insertion, not submission.

With voice input and the voice engine, send `talk.begin` while roaming with no focused desk. Include the gazed `agent_key`, its `previewStamp` as `stamp` and the new `clip_id`. Include the agent’s assigned `voice` when both Master and Voice are above zero. Omit it to submit silently. Empty `voice.end.error` confirms a direct agent submit, with the current binding when present and no terminal input grant. A voiced take can then play two replies via `voice.reply.text`, both with `confirm_id` set to `talk-<clip_id>`: the first text the agent records after the message, spoken while it still works, and the final message when the work ends. No other progress is spoken, and the final skips words already spoken. `more` indicates that something else is expected in the same take. It stays true on the last sentence of the early answer, so keep the take open however long the work lasts. A frame with empty `text` has no audio. With `more` it marks the end of the early answer; without `more` it ends a take that has nothing left to say. Any final frame without `more` ends the take. Let queued audio finish before ending it, even when that frame carries an `error`. Before delivery, `voice.cancel` drops the take; after delivery it stops the reply, not the already-sent message. On failure inspect the desk, never retry automatically. See [examples](golden.json) and [terminal safety](../../../docs/live-desk.md#native-input).

With voice input (no voice engine required), send `broadcast.begin` while roaming with no focused desk to deliver one silent message to up to 12 unique lead agents. Include a fresh `clip_id` and `targets`, each with `agent_key` and its `previewStamp` as `stamp`. Follow with one binary `voice.clip` or `voice.cancel`. Send `broadcast.drop` with `clip_id` and `agent_key` to permanently remove a recipient from the active clip before delivery. Targets are re-verified against the live roster and host prompt state before delivery; helpers, blocked prompts, unavailable panes and per-target send errors are skipped without aborting siblings. `voice.end` carries optional `sent` and `skipped` counts (0–12). An empty `error` confirms at least one agent received the message; no spoken reply is requested. Do not retry automatically.

With the voice engine, send `speech.replay` while roaming with no focused desk to read the last thing an agent wrote aloud. While it works, that is the newest complete text in its transcript, including a progress update followed by tool calls. Once it is done, that is its final reply, or its newest text if the turn stopped without one. Private thinking, tool output and errors are never read. Each request plays once and doesn’t follow later updates. Include the gazed `agent_key`, its `previewStamp` as `stamp`, a fresh `confirm_id` (`replay-<clip_id>`) and the assigned `voice`. It needs no terminal grant, drive access or microphone, and streams via `voice.reply.text` with the same `confirm_id` and PCM format 2 chunks (or a final error frame when no reply is available). `voice.cancel` stops playback.

With herdr-core 0.1.23, speech-to-text runs locally or stays off, even if an old configuration names a hosted transcriber. Clipboard PNGs have an 8 MiB raw limit on this backend. The companion uploads the file to the terminal's machine and inserts its mention only while the same seat grant is active. Neither dictation nor paste presses Enter.

On herdr-core, Talk sends once and plays only after a later turn finishes; there is no early-reply frame. Replay is available only when the agent is at rest. Both read the visible screen without history, fall back to status text and omit credential lines. Neither Talk nor Broadcast wakes a sleeping Alma pane.

`seen.share` is accepted for the focused lead, or while unfocused for a live non-helper lead acknowledged by a standing jump or roaming Talk/Replay. The companion verifies the exact finish identity and never marks seen optimistically.

## Link state

Use `link.state_changed` for transport transitions, `link.status()` for display and `link.received(frame)` for `link.state` updates. `READY` means authenticated IPC, not a populated roster. Read `link.mirror.agents` and `.machines` on `link.mirror.changed` and on initial world bind. Treat them as read-only. Ignore revision comparisons across restarts: a snapshot replaces both dictionaries and may lower `.rev`. A gap sets `.needs_snapshot` until a replacement arrives. On shutdown `launcher.stop()` or removing the launcher from the tree sends `bye`; never do this on world switch.

### Notes

On opening the notebook, send `notes.list` with a fresh request `id`. The companion returns up to 500 Markdown paths from the configured host in `notes.result`. `notes.create` takes a new Markdown path in General or one workspace and its text. A successful create returns the revision and admits the new path. Only `notes.read` with a listed or created path returns its full text and revision. Send `notes.save` with that path, revision and replacement text on autosave or explicit save. Each reply echoes the request ID. Ignore late replies.

The companion rechecks the content revision before writing and returns the new revision on success. The host has no atomic conditional write. Errors include `changed`, `missing`, `large`, `denied` and `unavailable`. Creation can also return `invalid`, `taken` or `unsupported`. Keep the draft on failure. Neither the world snapshot nor the PR subscription carries notes.
