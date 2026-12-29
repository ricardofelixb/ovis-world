# Meridian project rooms

## Find and watch an agent

The directory lists four leads per page across all floors. Teams that need input or approval come first, then teams with someone working, then resting teams. Away and stale leads appear last. Within each group, the board sorts by floor and desk. Focus the board to highlight rows with Up/Down or the mouse, flip pages with Left/Right, Page Up/Down, the wheel or the page arrows, and press Enter, E or click a live row to jump straight to that agent across floors, standing and facing them.

The top line shows the lead's own status. **IDLE** above **HELPERS 1/3** means the lead is resting while one of three live helpers works. A gold notice beside the count belongs to a helper. **NEED YOU** counts individual leads and helpers asking for input across all pages. Helpers without a live lead have no directory row and don't count toward board totals.

**F02 D09** means floor 02, desk 09. Open the FLOORS panel at the lift with E or Tab then Enter. Choose with Up/Down and Enter or click, or cancel with Escape. Facing the board, look to the right for desks 01–04, to the left for 05–08 and through the bookshelves beyond the salon for 09–12.

Aim at a lead and press E to quick-travel into their terminal seat, or press Enter or click to walk over and sit. Tab and Shift+Tab start in the room you're standing in, go through its leads in desk order, then the workspace's other rooms, then the rest of the floor. Press E on a Tab-selected lead to jump in front of them, standing and facing them, without opening the terminal. Tab then Enter walks over and sits. Looking around or starting to walk clears the Tab selection. Gamepad shoulders cycle targets, A walks to the target and B backs out. Use **+N** to page through helpers. A miniature opens a read-only watch on its team's monitor. Helpers without a parent remain read-only, with no dictation or seen receipts.

While roaming, **Ctrl+Tab** and **Ctrl+Shift+Tab** jump between live leads across all floors. They step forward or backward from the lead you're looking at or last jumped to, finishing your room, your workspace's other rooms on this floor and the rest of the floor before continuing across the other floors. A lead in another room doesn't count, even seen through glass. With no such lead, **Ctrl+Tab** starts at your room's visible live lead at or nearest the reticle, or at its first live lead if none is visible; **Ctrl+Shift+Tab** starts at its last. In the lobby, the gallery or a room without live leads, they start from the current floor, or from the next or previous occupied floor if this floor has none. On a connected host, when no floor has a live lead, they show **No live agents**. While seated, both shortcuts go to the terminal.

Agent search (**Ctrl+Shift+A**), the next alert (**Ctrl+Shift+E**), a notification click, these roaming shortcuts and an occupied desk in the office overview (**Ctrl+Shift+O**) jump to the agent without opening the terminal. You land standing and facing the agent, ready to talk, replay or sit. Landing from a jump, or starting roaming Talk or Replay on a finished lead, marks that finish seen so its notification clears and, once the host confirms a receipted finish, its desk lamp turns off. Choosing the desk you're already seated at keeps your seat. When no alerts are waiting, **Ctrl+Shift+E** flashes an **All caught up** caption. In the overview, gold marks agents who need you. Tab and Shift+Tab cycle through agents on the current floor. Use the arrow keys or mouse to select an empty desk. A **+** appears if you can hire there. Press Enter or click to open the hire card.

## Pull requests in the room

Each room has a board with the open pull requests of its workspace, read through the GitHub CLI (`gh`) on that workspace's PC. If the CLI is missing or signed out there, the board says so.

| Lamp | Meaning |
| --- | --- |
| Green | GitHub would merge it now, with no check running or failed |
| Red | Checks failed, changes were requested or it has conflicts |
| Amber | Anything else that is open, such as running checks or a pending review |
| Unlit | Draft |

The board holds eight cards per page, ready ones first, and counts later ones as **+N more** beside the page indicator like **1 / 2**. Each hanging card also carries a short status tag such as **READY**, **CHECKS FAILED**, **CHANGES**, **CONFLICTS** or **DRAFT**. A pull request that merges while you're in the room gets a **MERGED** stamp for about three minutes, then drops into the tray. Dimmed cards are the last known state, kept because a read failed or the host is away. World reads the list about every two minutes and each pull request at most every five while nothing about it changes, and only while its window is focused. Only rooms on the current floor are watched.

Look at any part of the board from within about three metres and press **Page Up** or **Page Down**. You can also scroll the wheel or click the brass page keys, even on a nearly empty page.

Press **Ctrl+Shift+P** to focus your room's board from anywhere on the floor. Move between cards with the arrows, **Tab** or **Shift+Tab**. Press **Esc** or **Ctrl+Shift+P** to leave board focus. Reduced motion skips the page turn.

Press **Enter** or **E** to pick up the selected card, or point at a card and click it. It turns over on its way to you and has the details on its back: the state in words, checks with the names of a few that failed, review, author and branches. **Left** and **Right** step directly to the previous or next card on the board, **Enter** opens the pull request in your browser, and **E** or **Esc** puts the card back in its slot, even while it is still moving. Scroll a long description with the wheel, the up and down arrows or **Page Up** and **Page Down**. With reduced motion the card appears at once.

A card you hold keeps up with its pull request, and goes away if the pull request leaves the board, the room changes hands, you change floors or the connection drops. World reuses a read from the last five minutes. If GitHub can't be read, the card says so in one line and keeps what it knows.

World uses `gh` in the room's checkout to read the description, size and age when you pick up a card.

## Talk while roaming

With [voices turned on](../README.md#turn-on-voices) and [speech to text set up](../README.md#set-up-speech-to-text), look directly at an agent or helper and tap **V**. Tap **V** again to transcribe and send to that same agent, even after you look away or move. **Esc** cancels the take or stops the reply. Nothing is sent on key release, loss of window focus or recording timeout. Change the Talk shortcut in **Settings → Controls → Roaming**. If something is missing, V and R show a short hint that says what. They never start a download.

This does not open the terminal or take control of it. An unsent draft or approval stays at the desk. If World can't confirm a send, check the desk before trying again.

Only roaming Talk and Replay request spoken replies. Aim at an agent or helper and press **R** to read the last thing it wrote aloud without opening the terminal or sending a prompt; press **R** again or **Esc** to stop. With **Master** and **Voice** above zero, you’ll hear the verified reply from the agent or helper you addressed. The voice shifts left or right as you turn and gets a little quieter as you walk away. If the speaker disappears or is replaced, playback stops. **Settings → Voices** previews play a fixed sample in the center. Set Voice to zero to mute replies without disabling the microphone.

Talk waits for the next turn to finish before reading a reply. Replay works only while the agent is at rest. World reads the visible answer, not a transcript or scrollback; if it cannot identify an answer, it falls back to status text. It omits credential lines and sends the text to the local voice engine. Other private text can still be read aloud.

## Integration

`game/core/world_loader.gd` exposes `loader.binder` after `world_ready`. `binder.seating.location(key)` returns the floor and desk. `binder.stations` holds the twelve physical desks reused by `binder.travel(number)`. `binder.desk_for_agent(key)` returns the active desk (shared by a lead and its helpers) or null off-floor. Testbench has one anchor and no HeroDesk. Directory pages use `board.set_directory` and never assign seats. `binder.needs_you_changed` and `board.flipped` describe status changes, not page turns.

## Idle glass

The nameplate and desk cues already show the pane and its state, so idle glass shows only large text on terminal paper, with no border. An alert line (**Approval pending**, **Needs input**, **Failed** or **Finished**) sits top-left, paired with a muted relative age tag (`just now`, `3m ago`, `2h ago`) top-right based on the agent's latest status timestamp. A dimmed one- or two-line excerpt of the user prompt (`› ...`, up to 200 characters) that triggered the displayed reply sits above the agent's latest reply. Without a prompt, the desk shows up to 520 characters across nine lines (eight or seven lines with a one- or two-line prompt), with an ellipsis if the text doesn't fit. A recognizable recent command such as `$ git diff` or `$ bun test`, or a plain tool label such as `Read file` or `5 tool calls`, appears below it. The desk omits command arguments, reasoning and tool output. An idle lead shows nothing. Empty, offline and stale desks read **Vacant**, **Away** or **Reconnecting**.

While a lead is working or blocked, the glass shows only its current turn. **Working** and the time spent on the request sit at the top, or the alert and its age if the agent needs you. The request follows in large text, up to three lines, then the agent's latest note from this turn, or its current plan step if it hasn't written one. Until there is either, the request grows to fill the glass. The last three different steps stay at the bottom with the current one in mint, such as **Reading ui/menu.gd**, **Editing ui/menu.gd** and **Running tests**. Steps name a file and its folder but never show command arguments or search terms. They don't expire during a long step. The previous exchange clears as soon as the agent starts working again, even before World has read the new turn.

Prompts and replies can include paths, inline URLs, configuration values and words like `password`. The preview skips standalone links and indented code lines. It stops before a code block or a paragraph containing a PEM header, a known token prefix or a URL with an embedded username and password. Other sensitive values can still appear.

When the office opens, World loads the latest reply of every eligible lead on every floor, whether or not its desk is on screen. Reads go through one first-in, first-out queue: at most four every 1 s, each lead queued once. A pending **Finished** notification dispatches immediately on the next poll tick without waiting for the regular batch window. After that, a desk reads again only on roster activity. Walking, turning, changing floors or replaying an unchanged roster sends nothing, and an idle office sends no requests. A read that gets no answer within 12 s is retried once, at the back of the queue.

Activity is a status, plan, snippet, finish, context or background-task change in the roster. The companion checks the pane's visible screen through herdr-core without opening an interactive attachment. A seated watch and disconnected links never ask. Previews never focus, mark seen or save content.

The last safe reply stays in memory, keyed by lead, without a time limit, so walking back or changing floors shows it at once. At rest, an empty refresh or a tool update leaves it there until a new reply arrives in the same conversation. A new turn replaces it. Pending reads and tool activity expire after 12 s or when a new turn starts. A change of conversation, occupant, session, terminal or link clears the whole preview, as does going offline. Nothing is written to disk.

The large **Finished** notification can show up to three lines of the verified final answer below the agent's name. It uses the same preview read, even on another floor. World waits for that read before it shows the notification or plays the completion chirp and caption: at most 3.5 s, and never the 12 s retry. The notification, chirp and caption then start together, and the notification stays for 6.5 s. If no verified answer arrives in time, World shows the normal notification instead. A later answer never fills it in or restarts the timer, and the chirp plays once even when an Approval or Needs you notification interrupts and the Finished one resumes. While it waits, the compact badge leaves that finish out but keeps every other unread item. Approval and Needs you never wait. A finish for the focused lead, a lead without verified final replies, or one beyond the four-notification queue gets its chirp without waiting. A finish that is seen, focused or disconnected while waiting is dropped silently. A previous reply, progress message or plan stays off the notification. The compact badge never includes the reply.

Every graphics preset uses this design. High and Ultra render every idle card at 1920×1080. Low and Medium use a quarter-resolution card for distant desks. A shader averages the card's texels at distance and oblique angles, because viewport textures have no mipmaps.

## Watch a terminal

After checking the approach and identity, `Session.focus(key)` watches the selected terminal through the companion. The companion keeps one socket open per connected machine, so switching desks detaches and reattaches on it instead of reconnecting. Only that desk's `monitor_surface` displays the live viewport. `Session.focus("")` restores idle glass when the watch ends. `Session.depart()` also clears the seat on exit, loss of range (8 m), reassignment or floor change. A reconnect requires a fresh selection. Never infer activity from grid redraws or send `seen.share` on retries or on returning to the window.

## Open a file from the terminal

Click a path in the seated panel or in fullscreen to open the file large over the terminal. World links absolute paths, Windows drive paths, `~/` paths, `file:///` URIs, paths relative to the pane's folder such as `docs/photo.png`, and bare names such as `main.ts`. In plain text the file name needs an extension, so slash commands and dates stay text, and a path with spaces needs quotes or backticks around it. Quoted text with spaces links as one path when it starts with a capital or a folder. Otherwise only its absolute paths link, so `cat src/a.ts` in quotes does not. A bare name must end in a common code, text, config or image type (`BARE_EXTENSIONS` in `companion/src/terminal/screen.ts`), and product names such as `Node.js`, calls such as `console.log` and domains stay text. Paths with `..` are not links, because file lookup rejects them. Nor is a path that an agent's own line wrapping split over two rows: when World can't tell whether an indented row continues the one above, it links neither piece. A line after a path (`a.ts:12`, `a.ts#L12`) is part of the link. The text view opens at that line and highlights it. An OSC 8 link can point at any file with an absolute path. Web links still open in your browser. A file path never leaves World.

The file is read from the agent's own PC, through herdr-core, and only after the click. When several files have the name, World lists up to 10 of them: click one, or choose it with the arrows and Enter. The host decides what you may read: it refuses watch-only devices and protected folders. World shows PNG, JPEG and WebP images up to 4 MiB, 40 megapixels and 16,384 pixels a side, and text files. For any other type it shows the name, folder, size and PC without reading the file. Contents stay in memory until you close the file.

The text view is read-only, with line numbers and code colors. It shows the first 1 MiB or 20,000 lines of a file, cuts lines at 10,000 characters and says so when it does.

A `.md`, `.markdown` or `.mdx` file opens formatted: headings, emphasis, code, lists, task lists, quotes, simple tables, rules and links, with front matter as a plain block. **Text** shows the file as written and **Formatted** goes back, without reading it again. A link with a line opens in the text view, because the formatted one has no line numbers. The formatted view shows the first 512 KiB or 10,000 lines. A table with more than 12 columns, or past 10,000 table cells in one file, shows as written. It is not a full Markdown parser, so what it does not understand, HTML included, shows as written. Web links open in your browser and no other link does anything. Nothing is loaded because of a file: an image shows as its alt text and path.

In both views the arrows, Page Up, Page Down, Home and End scroll, the mouse selects and **Ctrl+C** copies.

While a file is open, no key, paste, click, wheel or dictation reaches the terminal. **Esc**, **Close** or a click outside closes the file and cancels an unfinished read. You keep your seat and input control. The file also closes if you switch to another app, the agent, desk or floor changes, or the link drops.

## Native input

A deliberate sit with a lead checks drive access and the agent's identity while it asks for interaction on the machine's herdr-core connection. Only when both pass does it attach once at the desk's size (or the pane's own size on a fixed pane). Until then it never sizes the pane, and a failed check leaves the desk read-only. Focus without a sit stays a read-only watch that never resizes. World waits for input readiness, never requests takeover and never replays keys. Enter submits directly. Shift+Enter sends the agent newline. Releasing control keeps the watch. Alt-Tab or opening a link keeps the feed, panel or fullscreen view, and any valid grant live. While away, World drops input, clears held keys and cancels dictation. It never marks new work seen just because the watch stays live. If the grant is lost, returning does not request another one. See the [v1 handoff](../contracts/ipc/v1/README.md#focused-terminal).

At a desk, **Esc** sends Escape to the focused terminal only while you have input control. It keeps you seated and leaves fullscreen on. **F11** toggles fullscreen. **Ctrl+Shift+Q** stands up directly from either view without typing. **Ctrl+Shift+O** opens the office overview while seated or roaming. While a menu or the overview is open, Esc closes it instead of reaching the terminal.

Ctrl+Shift+Space binds a recording to the current grant. **Esc** cancels dictation. World drops terminal keystrokes during the take, including while waiting for insertion. It passes only the final, single-line text to the active herdr-core attachment. It never substitutes keystrokes, appends Enter or sends a second request after an uncertain result. Loss of focus, readiness or identity cancels the take. Cancellation cannot undo bytes the host already wrote.

Before inserting, the companion rechecks drive access, terminal identity, foreground agent, binding, pending prompts and the active input grant. A program can change on the same PTY after the last check. Don't dictate sensitive text, and check the prompt before pressing Enter.

Seated typing and dictation never request speech. Read replies in the terminal.
