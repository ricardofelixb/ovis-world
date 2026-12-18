# Reading Room integration

`game/core/world_loader.gd` exposes `loader.binder` after `world_ready`. `binder.desk` is the single HeroDesk below `desk_slot_reading_room` in Meridian. Use `desk.get_node("monitor_surface")` and `desk.get_node("focus_camera")`. The guest faces -Z. Testbench has no HeroDesk.

- s16: `binder.bind(&"desk_slot_reading_room", key)` calls an agent without focusing. Board rows support click, Up/Down, PageUp/PageDown and Enter. `Session.desk_agent_key` is the occupant. Use `Session.focus(Session.desk_agent_key)` only on actual near focus and `Session.focus("")` on exit. `Session.desk_in_range` rejects focus beyond 8 m, and the binder blurs on exit. When the board is active, route Up/Down to `binder.board.move(±1)` and Enter to `binder.board.activate()`. Leave board clicks unhandled for the board's own ray test.
- s15: `Session.focus_changed` and the existing `focus.set` IPC own the watch. Swap the monitor texture only while focused. Restore the desk's `Terminal` viewport on blur. Call `binder.output(agent_key, bytes_per_second, spill_color)` on observed output and with zero on silence. Never infer activity from grid redraws. The binder handles stale, blur and distance. Keep `seen.share` separate from watch startup, resync and retries. In `companion/src/main.ts`, pass the watch handler as the second `startIpc` argument and retain the third (receipt) handler.
- s17: `binder.needs_you_changed(count)` and `binder.board.flipped` describe status transitions, not redraws or page changes.

## Native input

A deliberate sit requests interaction on the existing, non-sizing Ovis attachment. World waits for permission and input readiness, never requests takeover and never replays keys. Enter submits directly. Shift+Enter sends the agent newline. Releasing control keeps the watch. Blur detaches. See the [v1 handoff](../contracts/ipc/v1/README.md#focused-terminal).

Ctrl+Shift+Space binds a recording to the current grant. World drops keys during the take, including while waiting for insertion. It passes only the final, single-line text to Ovis `terminal-insert`. It never substitutes keystrokes, appends Enter or sends a second request after an uncertain result. Loss of focus, readiness or identity cancels the take. Cancellation cannot undo bytes the host already wrote.

Before inserting, the companion rechecks drive access, machine, pane, terminal, foreground coding agent, session identity, any supplied target binding, pending prompts and held input. HC need not supply a chat ID when terminal identity is verifiable. The host checks the attachment, readiness and password prompts at write time. **Same-PTY race:** Ovis doesn't accept an expected conversation or foreground program on `insert`. A different prompt, program or shell can take over that PTY between the last check and the write. Don't dictate sensitive text. Check the prompt before pressing Enter.

Spoken replies require accepted literal input, a pre-Enter transcript baseline and the exact next user turn in the same history. Edits, missing evidence, other turns or a switch can leave the reply silent. World ignores unbound pane text. It never delays typing to wait for attribution.
