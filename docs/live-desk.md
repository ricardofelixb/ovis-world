# Reading Room integration

`game/core/world_loader.gd` exposes `loader.binder` after `world_ready`. `binder.desk` is the single HeroDesk below `desk_slot_reading_room` in Meridian. Use `desk.get_node("monitor_surface")` and `desk.get_node("focus_camera")`. The guest faces -Z. Testbench has no HeroDesk.

- s16: `binder.bind(&"desk_slot_reading_room", key)` calls an agent without focusing. Board rows support click, Up/Down, PageUp/PageDown and Enter. `Session.desk_agent_key` is the occupant. Use `Session.focus(Session.desk_agent_key)` only on actual near focus and `Session.focus("")` on exit. The binder blurs beyond 8 m. Keep the board's unhandled inputs available outside focus.
- s15: `Session.focus_changed` and the existing `focus.set` IPC own the watch. Swap the monitor texture only while focused. Restore the desk's `Terminal` viewport on blur. Call `binder.output(agent_key, bytes_per_second, spill_color)` on observed output and with zero on silence. Never infer activity from grid redraws. The binder handles stale, blur and distance. Keep `seen.share` separate from watch startup, resync and retries.
- s17: `binder.needs_you_changed(count)` and `binder.board.flipped` describe status transitions, not redraws or page changes.
