# Meridian project rooms

## Find and watch an agent

Browse the directory with Up/Down, Page Up/Down, Enter or a click. It lists leads and helpers across floors. A row only changes the page. For example, **F02 D09** means floor 02, Library, desk 09. Use the FLOORS panel at the lift (E or Tab then Enter), choose with Up/Down and Enter or click, and cancel with Escape. Each floor has the Team Room on the right of the board (01–04), Glass Studio on the left (05–08) and Library beyond the salon through the bookshelves (09–12).

Aim and press E or click. Tab and Shift+Tab select by name, including distant helpers. Enter and E follow that selection until you look around or start walking. Gamepad shoulders cycle targets, A selects and B backs out. Use **+N** to page through helpers. A miniature opens a read-only watch on its team's monitor. Helpers without a parent remain read-only, with no dictation or seen receipts.

## Integration

`game/core/world_loader.gd` exposes `loader.binder` after `world_ready`. `binder.seating.location(key)` returns the floor and desk. `binder.stations` holds the twelve physical desks reused by `binder.travel(number)`. `binder.desk_for_agent(key)` returns the active desk (shared by a lead and its helpers) or null off-floor. Testbench has one anchor and no HeroDesk. Directory pages use `board.set_directory` and never assign seats. `binder.needs_you_changed` and `board.flipped` describe status changes, not page turns.

After checking the approach and identity, `Session.focus(key)` watches the selected terminal through the companion. Only that desk's `monitor_surface` displays the live viewport. `Session.focus("")` restores idle glass on blur. Resume with Enter or a monitor click. `Session.depart()` also clears the seat on exit, loss of range (8 m), reassignment or floor change. A reconnect requires a fresh selection. Never infer activity from grid redraws or send `seen.share` on retries.

## Native input

A deliberate sit with a lead requests interaction on the existing, non-sizing Ovis attachment. World waits for permission and input readiness, never requests takeover and never replays keys. Enter submits directly. Shift+Enter sends the agent newline. Releasing control keeps the watch. Blur detaches. See the [v1 handoff](../contracts/ipc/v1/README.md#focused-terminal).

Ctrl+Shift+Space binds a recording to the current grant. World drops keys during the take, including while waiting for insertion. It passes only the final, single-line text to Ovis `terminal-insert`. It never substitutes keystrokes, appends Enter or sends a second request after an uncertain result. Loss of focus, readiness or identity cancels the take. Cancellation cannot undo bytes the host already wrote.

Before inserting, the companion rechecks drive access, machine, pane, terminal, foreground coding agent, session identity, any supplied target binding, pending prompts and held input. HC need not supply a chat ID when terminal identity is verifiable. The host checks the attachment, readiness and password prompts at write time. **Same-PTY race:** Ovis doesn't accept an expected conversation or foreground program on `insert`. A different prompt, program or shell can take over that PTY between the last check and the write. Don't dictate sensitive text. Check the prompt before pressing Enter.

Spoken replies require accepted literal input, a pre-Enter transcript baseline and the exact next user turn in the same history. Edits, missing evidence, other turns or a switch can leave the reply silent. World ignores unbound pane text. It never delays typing to wait for attribution.
