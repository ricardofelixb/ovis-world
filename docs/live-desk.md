# Meridian project rooms

## Find and watch an agent

The directory lists four leads per page across all floors. Teams that need input or approval come first, then teams with someone working, then resting teams. Away and stale leads appear last. Within each group, the board sorts by floor and desk. Browse with Up/Down, Page Up/Down, Enter or a click. A row only changes the page.

The top line shows the lead's own status. **IDLE** above **HELPERS 1/3** means the lead is resting while one of three live helpers works. A gold notice beside the count belongs to a helper. **NEED YOU** counts individual leads and helpers asking for input across all pages. Helpers without a live lead have no directory row and don't count toward board totals.

**F02 D09** means floor 02, desk 09. Open the FLOORS panel at the lift with E or Tab then Enter. Choose with Up/Down and Enter or click, or cancel with Escape. Facing the board, look to the right for desks 01–04, to the left for 05–08 and through the bookshelves beyond the salon for 09–12.

Aim at a lead and press E to quick-travel into their terminal seat, or press Enter or click to walk over and sit. Tab and Shift+Tab start in the room you're standing in, go through its leads in desk order, then the workspace's other rooms, then the rest of the floor. Press E on a Tab-selected lead to jump in front of them, standing and facing them, without opening the terminal. Tab then Enter walks over and sits. Looking around or starting to walk clears the Tab selection. Gamepad shoulders cycle targets, A walks to the target and B backs out. Use **+N** to page through helpers. A miniature opens a read-only watch on its team's monitor. Helpers without a parent remain read-only, with no dictation or seen receipts.

While roaming, **Ctrl+Tab** and **Ctrl+Shift+Tab** jump between live leads on the current floor. They step forward or backward from the lead you're looking at or last jumped to, in the same room-first order as Tab. A lead in another room doesn't count, even seen through glass. With no such lead, **Ctrl+Tab** starts at your room's visible live lead at or nearest the reticle, or at its first live lead if none is visible. **Ctrl+Shift+Tab** starts at its last. In the lobby, the gallery or a room without live leads, they start from any lead on the floor. On a connected host, a floor with no live leads shows **No live agents**. While seated, both shortcuts go to the terminal.

Agent search (**Ctrl+Shift+A**), the next alert (**Ctrl+Shift+E**), a notification click, these roaming shortcuts and an occupied desk in the office overview (**Ctrl+Shift+O**) jump to the agent without opening the terminal. You land standing and facing the agent, ready to talk, replay or sit. Landing from a jump, or starting roaming Talk or Replay on a finished lead, marks that finish seen so its notification clears and, once the host confirms a receipted finish, its desk lamp turns off. Choosing the desk you're already seated at keeps your seat. When no alerts are waiting, **Ctrl+Shift+E** flashes an **All caught up** caption. In the overview, gold marks agents who need you. Tab and Shift+Tab cycle through agents on the current floor. Use the arrow keys or mouse to select an empty desk. A **+** appears if you can hire there. Press Enter or click to open the hire card.

## Pull requests in the room

Each room has a board with the open pull requests of its workspace, read through the GitHub CLI (`gh`) on that workspace's PC. If the CLI is missing or signed out there, the board says so.

| Lamp | Meaning |
| --- | --- |
| Green | GitHub would merge it now, with no check running or failed |
| Red | Checks failed, changes were requested or it has conflicts |
| Amber | Anything else that is open, such as running checks or a pending review |
| Unlit | Draft |

The board holds eight cards, ready ones first, and counts the rest as **+N more**. A pull request that merges while you're in the room gets a **MERGED** stamp for about three minutes. Dimmed cards are the last known state, kept because a read failed or the host is away. World reads the list about every two minutes and each pull request at most every five while nothing about it changes, and only while its window is focused. The list of every other floor's PC is read once, after the floor you're on, so those boards are already full when you get there.

Look at a card from up to about three metres away and press **E** to pick it up. A click or **Enter** does the same. It turns over on its way to you and has the details on its back: the state in words, checks with the names of a few that failed, review, unresolved threads, author and branches. **Enter** opens the pull request in your browser. **E** or **Esc** puts the card back in its slot, even while it is still moving. Scroll a long description with the wheel, the up and down arrows or **Page Up** and **Page Down**. With reduced motion the card appears at once.

A card you hold keeps up with its pull request, and goes away if the pull request leaves the board, the room changes hands, you change floors or the connection drops. World reuses a read from the last five minutes. If GitHub can't be read, the card says so in one line and keeps what it knows.

Some Ovis forks also serve a pull request's description, size and age. World asks a host once per connection whether it does, and then shows them for pull requests on the PC World is connected to, in repositories its GitHub accounts list. Other cards leave those rows out.

## Talk while roaming

With voice input and the voice engine installed, look directly at an agent or helper and tap **V**. Tap **V** again to transcribe and send to that same agent, even after you look away or move. **Esc** cancels the take or stops the reply. Nothing is sent on key release, loss of window focus or recording timeout. Change the Talk shortcut in **Settings → Controls → Roaming**.

This does not open the terminal or take control of it. An unsent draft or approval stays at the desk. If World can't confirm a send, check the desk before trying again.

Only roaming Talk and Replay request spoken replies. Aim at an agent or helper and press **R** to read the last thing it wrote aloud without opening the terminal or sending a prompt; press **R** again or **Esc** to stop. With **Master** and **Voice** above zero, you’ll hear the verified reply from the agent or helper you addressed. The voice shifts left or right as you turn and gets a little quieter as you walk away. If the speaker disappears or is replaced, playback stops. **Settings → Voices** previews play a fixed sample in the center. Set Voice to zero to mute replies without disabling the microphone.

Each V message gets at most two spoken replies. While the agent works, World checks its transcript every 1 to 3 seconds and reads the first text recorded after your message. When the work ends, it reads the final message without repeating words you already heard. It reads no other progress. The first text can be an ordinary progress note, and agents often take in a message only between steps, so it can take a moment. If the work ends before World finds that text, you hear only the final message. The take stops if the agent needs an approval.

While the agent works, **R** reads the newest complete text in its transcript, even a progress update followed by tool calls. During a long command that text can be minutes old. If the agent hasn’t written anything since your last message, R reads its previous text when the same transcript read includes it, otherwise you see **No reply to play.** When the agent is done, R reads its final reply, or its newest text if the turn stopped without one. R never reads private thinking, tool output or errors. It speaks once per press and doesn’t follow later updates.

If Codex has no transcript, World waits for a V message’s work to end and checks the visible answer. Without a completion footer, it checks again after the screen settles. R can’t read progress updates there. World sends the answer to the host’s speech service in chunks of up to 1,000 characters, keeping prose and link text but stripping code blocks, tables and URLs. The desk preview’s privacy filters don’t apply. Private text can be read aloud.

## Integration

`game/core/world_loader.gd` exposes `loader.binder` after `world_ready`. `binder.seating.location(key)` returns the floor and desk. `binder.stations` holds the twelve physical desks reused by `binder.travel(number)`. `binder.desk_for_agent(key)` returns the active desk (shared by a lead and its helpers) or null off-floor. Testbench has one anchor and no HeroDesk. Directory pages use `board.set_directory` and never assign seats. `binder.needs_you_changed` and `board.flipped` describe status changes, not page turns.

## Idle glass

The nameplate and desk cues already show the pane and its state, so idle glass shows only large text on terminal paper, with no border. An alert line (**Approval pending**, **Needs input**, **Failed** or **Finished**) sits top-left, paired with a muted relative age tag (`just now`, `3m ago`, `2h ago`) top-right based on the agent's latest status timestamp. A dimmed one- or two-line excerpt of the user prompt (`› ...`, up to 200 characters) that triggered the displayed reply sits above the agent's latest reply. Without a prompt, the desk shows up to 520 characters across nine lines (eight or seven lines with a one- or two-line prompt), with an ellipsis if the text doesn't fit. A recognizable recent command such as `$ git diff` or `$ bun test`, or a plain tool label such as `Read file` or `5 tool calls`, appears below it. The desk omits command arguments, reasoning and tool output. An idle lead shows nothing. Empty, offline and stale desks read **Vacant**, **Away** or **Reconnecting**.

While a lead is working or blocked, the glass shows only its current turn. **Working** and the time spent on the request sit at the top, or the alert and its age if the agent needs you. The request follows in large text, up to three lines, then the agent's latest note from this turn, or its current plan step if it hasn't written one. Until there is either, the request grows to fill the glass. The last three different steps stay at the bottom with the current one in mint, such as **Reading ui/menu.gd**, **Editing ui/menu.gd** and **Running tests**. Steps name a file and its folder but never show command arguments or search terms. They don't expire during a long step. The previous exchange clears as soon as the agent starts working again, even before World has read the new turn.

Prompts and replies can include paths, inline URLs, configuration values and words like `password`. The preview skips standalone links and indented code lines. It stops before a code block or a paragraph containing a PEM header, a known token prefix or a URL with an embedded username and password. Other sensitive values can still appear.

When the office opens, World loads the latest reply of every eligible lead on every floor, whether or not its desk is on screen. Reads go through one first-in, first-out queue: at most four every 1 s, each lead queued once. A pending **Finished** notification dispatches immediately on the next poll tick without waiting for the regular batch window. After that, a desk reads again only when Ovis reports activity for it. Walking, turning, changing floors or replaying an unchanged roster sends nothing, and an idle office sends no requests. A read that gets no answer within 12 s is retried once, at the back of the queue.

Activity is a status, plan, snippet, finish or revision change in the roster. Inside one working turn, the companion also asks Ovis for detached `conversation-watch` interest (feature `conversation-watch-detached`, up to 32 panes per machine connection). It never shows those events or their text; each is only a hint for that lead. Hints are coalesced over 250 ms, and a reconnect hints each watched lead once. Hosts without the feature, and readers that never emit `conversation-changed` or `conversation-delta`, refresh only on roster status changes, so progress within a long turn can lag until the status changes.

The companion reads the last two exchanges through the Ovis SDK, even for watch-only agents without a send target. If Ovis reports no native history for a verified Codex pane, the companion can read its visible screen once. A seated watch and disconnected links never ask. Previews never attach, focus, mark seen or save content.

The last safe reply stays in memory, keyed by lead, without a time limit, so walking back or changing floors shows it at once. At rest, an empty refresh or a tool update leaves it there until a new reply arrives in the same conversation. A new turn replaces it. Pending reads and tool activity expire after 12 s or when a new turn starts. A change of conversation, occupant, session, terminal or link clears the whole preview, as does a refusal or going offline. Nothing is written to disk.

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
