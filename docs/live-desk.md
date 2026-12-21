# Meridian project rooms

## Find and watch an agent

The directory lists four leads per page across all floors. Teams that need input or approval come first, then teams with someone working, then resting teams. Away and stale leads appear last. Within each group, the board sorts by floor and desk. Browse with Up/Down, Page Up/Down, Enter or a click. A row only changes the page.

The top line shows the lead's own status. **IDLE** above **HELPERS 1/3** means the lead is resting while one of three live helpers works. A gold notice beside the count belongs to a helper. **NEED YOU** counts individual leads and helpers asking for input across all pages. Helpers without a live lead have no directory row and don't count toward board totals.

**F02 D09** means floor 02, desk 09. Open the FLOORS panel at the lift with E or Tab then Enter. Choose with Up/Down and Enter or click, or cancel with Escape. Facing the board, look to the right for desks 01–04, to the left for 05–08 and through the bookshelves beyond the salon for 09–12.

Aim and press E to quick-travel with a brief fade, or press Enter or click to walk over. Tab and Shift+Tab cycle lead agents by name; E quick-travels and Enter walks until you look around or start walking. Gamepad shoulders cycle targets, A walks to the target and B backs out. Use **+N** to page through helpers. A miniature opens a read-only watch on its team's monitor. Helpers without a parent remain read-only, with no dictation or seen receipts.

Agent search (**Ctrl+Shift+A**), the next alert (**Ctrl+Shift+E**), a notification click, roaming **Ctrl+Tab** / **Ctrl+Shift+Tab** and an occupied desk in the office overview (**Ctrl+Shift+O**) jump to the agent without opening the terminal. You land standing and facing the agent, ready to talk, replay or sit. Landing from a jump, or starting roaming Talk or Replay on a finished lead, marks that finish seen so its notification clears and, once the host confirms a receipted finish, its desk lamp turns off. Choosing the desk you're already seated at keeps your seat. When no alerts are waiting, **Ctrl+Shift+E** flashes an **All caught up** caption. In the overview, gold marks agents who need you. Tab and Shift+Tab cycle through agents on the current floor. Use the arrow keys or mouse to select an empty desk. A **+** appears if you can hire there. Press Enter or click to open the hire card.

## Talk while roaming

On an Ovis fork with voice input and speech, look directly at an agent or helper and tap **V**. Tap **V** again to transcribe and send to that same agent, even after you look away or move. **Esc** cancels the take or stops the reply. Nothing is sent on key release, loss of window focus or recording timeout. Change the Talk shortcut in **Settings → Controls → Roaming**.

This does not open the terminal or take control of it. An unsent draft or approval stays at the desk. If World can't confirm a send, check the desk before trying again.

Only roaming Talk and Replay request spoken replies. Aim at an agent or helper and press **R** to read its latest verified reply aloud without opening the terminal or sending a prompt; press **R** again or **Esc** to stop. With **Master** and **Voice** above zero, you’ll hear the verified reply from the agent or helper you addressed. The voice shifts left or right as you turn and gets a little quieter as you walk away. If the speaker disappears or is replaced, playback stops. **Settings → Voices** previews play a fixed sample in the center. Set Voice to zero to mute replies without disabling the microphone.

If Codex has no transcript, World checks the visible answer. Without a completion footer, it checks again after the screen settles. World sends the answer to the host’s speech service in chunks of up to 1,000 characters, keeping prose and link text but stripping code blocks, tables and URLs. The desk preview’s privacy filters don’t apply. Private text can be read aloud.

## Integration

`game/core/world_loader.gd` exposes `loader.binder` after `world_ready`. `binder.seating.location(key)` returns the floor and desk. `binder.stations` holds the twelve physical desks reused by `binder.travel(number)`. `binder.desk_for_agent(key)` returns the active desk (shared by a lead and its helpers) or null off-floor. Testbench has one anchor and no HeroDesk. Directory pages use `board.set_directory` and never assign seats. `binder.needs_you_changed` and `board.flipped` describe status changes, not page turns.

## Idle glass

The nameplate and desk cues already show the pane and its state, so idle glass shows only large text on terminal paper, with no border. An alert line (**Approval pending**, **Needs input**, **Failed** or **Finished**) sits above the agent's latest reply. The desk shows up to 420 characters across eight lines, with an ellipsis if the text doesn't fit. A recognizable recent command such as `$ git diff` or `$ bun test`, or a plain tool label such as `Read file` or `5 tool calls`, appears below it. The desk omits command arguments, user messages, reasoning and tool output. Without an update, a working or blocked lead shows its current plan step. An idle lead shows nothing. Empty, offline and stale desks read **Vacant**, **Away** or **Reconnecting**.

Replies can include paths, inline URLs, configuration values and words like `password`. The preview skips standalone links and indented code lines. It stops before a code block or a paragraph containing a PEM header, a known token prefix or a URL with an embedded username and password. Other sensitive values can still appear.

When the office opens, World loads the latest reply of every eligible lead on every floor, whether or not its desk is on screen. Reads go through one first-in, first-out queue: at most four every 1 s, each lead queued once. A pending **Finished** notification dispatches immediately on the next poll tick without waiting for the regular batch window. After that, a desk reads again only when Ovis reports activity for it. Walking, turning, changing floors or replaying an unchanged roster sends nothing, and an idle office sends no requests. A read that gets no answer within 12 s is retried once, at the back of the queue.

Activity is a status, plan, snippet, finish or revision change in the roster. Inside one working turn, the companion also asks Ovis for detached `conversation-watch` interest (feature `conversation-watch-detached`, up to 32 panes per machine connection). It never shows those events or their text; each is only a hint for that lead. Hints are coalesced over 250 ms, and a reconnect hints each watched lead once. Hosts without the feature, and readers that never emit `conversation-changed` or `conversation-delta`, refresh only on roster status changes, so progress within a long turn can lag until the status changes.

The companion reads the last two exchanges through the Ovis SDK, even for watch-only agents without a send target. If Ovis reports no native history for a verified Codex pane, the companion can read its visible screen once. A seated watch and disconnected links never ask. Previews never attach, focus, mark seen or save content.

The last safe reply stays in memory, keyed by lead, without a time limit, so walking back or changing floors shows it at once. A new prompt, an empty refresh or a tool update leaves it there until a new reply arrives in the same conversation. Pending reads and tool activity expire after 12 s or when a new turn starts. A change of conversation, occupant, session, terminal or link clears the whole preview, as does a refusal or going offline. Nothing is written to disk.

The large **Finished** notification can show up to three lines of the verified final answer below the agent's name. It uses the same preview read, even on another floor. World waits for that read before it shows the notification or plays the completion chirp and caption: at most 3.5 s, and never the 12 s retry. The notification, chirp and caption then start together, and the notification stays for 6.5 s. If no verified answer arrives in time, World shows the normal notification instead. A later answer never fills it in or restarts the timer, and the chirp plays once even when an Approval or Needs you notification interrupts and the Finished one resumes. While it waits, the compact badge leaves that finish out but keeps every other unread item. Approval and Needs you never wait. A finish for the focused lead, a lead without verified final replies, or one beyond the four-notification queue gets its chirp without waiting. A finish that is seen, focused or disconnected while waiting is dropped silently. A previous reply, progress message or plan stays off the notification. The compact badge never includes the reply.

Every graphics preset uses this design. High and Ultra render every idle card at 1920×1080. Low and Medium use a quarter-resolution card for distant desks. A shader averages the card's texels at distance and oblique angles, because viewport textures have no mipmaps.

## Watch a terminal

After checking the approach and identity, `Session.focus(key)` watches the selected terminal through the companion. The companion keeps one socket open per connected machine, so switching desks detaches and reattaches on it instead of reconnecting. Output arrives zstd-compressed from Ovis servers that support it. Only that desk's `monitor_surface` displays the live viewport. `Session.focus("")` restores idle glass when the watch ends. `Session.depart()` also clears the seat on exit, loss of range (8 m), reassignment or floor change. A reconnect requires a fresh selection. Never infer activity from grid redraws or send `seen.share` on retries or on returning to the window.

## Native input

A deliberate sit with a lead checks drive access and the agent's identity while it asks for interaction on the machine's open Ovis socket. Only when both pass does it attach once at the desk's size (or the pane's own size on a fixed pane). Until then it never sizes the pane, and a failed check leaves the desk read-only. Focus without a sit stays a read-only watch that never resizes. World waits for input readiness, never requests takeover and never replays keys. Enter submits directly. Shift+Enter sends the agent newline. Releasing control keeps the watch. Alt-Tab or opening a link keeps the feed, panel or fullscreen view, and any valid grant live. While away, World drops input, clears held keys and cancels dictation. It never marks new work seen just because the watch stays live. If the grant is lost, returning does not request another one. See the [v1 handoff](../contracts/ipc/v1/README.md#focused-terminal).

At a desk, **Esc** sends Escape to the focused terminal only while you have input control. It keeps you seated and leaves fullscreen on. **F11** toggles fullscreen. **Ctrl+Shift+Q** stands up directly from either view without typing. **Ctrl+Shift+O** opens the office overview while seated or roaming. While a menu or the overview is open, Esc closes it instead of reaching the terminal.

Ctrl+Shift+Space binds a recording to the current grant. **Esc** cancels dictation. World drops terminal keystrokes during the take, including while waiting for insertion. It passes only the final, single-line text to Ovis `terminal-insert`. It never substitutes keystrokes, appends Enter or sends a second request after an uncertain result. Loss of focus, readiness or identity cancels the take. Cancellation cannot undo bytes the host already wrote.

Before inserting, the companion rechecks drive access, machine, pane, terminal, foreground coding agent, session identity, any supplied target binding, pending prompts and held input. HC need not supply a chat ID when terminal identity is verifiable. The host checks the attachment, readiness and password prompts at write time. **Same-PTY race:** Ovis doesn't accept an expected conversation or foreground program on `insert`. A different prompt, program or shell can take over that PTY between the last check and the write. Don't dictate sensitive text. Check the prompt before pressing Enter.

Seated typing and dictation never request speech. Read replies in the terminal.
