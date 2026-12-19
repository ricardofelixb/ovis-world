extends "res://tests/case.gd"

const IdleScreen = preload("res://worlds/meridian/desk/idle_screen.gd")
const TerminalView = preload("res://core/terminal/terminal_view.gd")


func _make_viewport() -> SubViewport:
	var view := SubViewport.new()
	view.size = Vector2i(480, 270)
	view.size_2d_override = Vector2i(1920, 1080)
	view.size_2d_override_stretch = true
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	return view


func test_idle_screen_tracks_snippet_clears_when_unavailable_and_repaints_only_on_change() -> void:
	var view := _make_viewport()
	var screen := IdleScreen.new()
	view.add_child(screen)

	var initial: Variant = screen.get("snippet")
	check(initial is String and str(initial) == "", "snippet starts empty")
	check(screen.get_child_count() == 0, "no extra child nodes")

	screen.display("GARDEN", "STUDIO", "F01 / D02")
	check(view.render_target_update_mode == SubViewport.UPDATE_ONCE, "display change repaints")
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	screen.display("GARDEN", "STUDIO", "F01 / D02")
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "identical display skips repaint")

	var now := roundi(Time.get_unix_time_from_system() * 1000)
	var agent := {
		"key": "conv:local:orbit",
		"paneName": "Auth refactor",
		"label": "Auth refactor",
		"agentKind": "codex",
		"attention": "working",
		"freshness": "live",
		"changedAt": now - 125000,
		"snippet": "  2/5 · Running\ttests\nfor idle card  ",
	}
	screen.show_agent(agent, 2, false)
	check(screen.agent_name == "AUTH REFACTOR" and screen.status == "WORKING", "preserves public uppercase fields")
	check(screen.active == 2 and screen.age == "2m", "tracks helpers and elapsed age")
	check(str(screen.get("snippet")) == "2/5 · Running tests for idle card", "sanitizes and stores live snippet")
	check(view.render_target_update_mode == SubViewport.UPDATE_ONCE, "agent update repaints")

	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	screen.show_agent(agent, 2, false)
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "identical agent skips repaint")

	agent.snippet = "3/5 · Verifying screen redraw"
	screen.show_agent(agent, 2, false)
	check(str(screen.get("snippet")) == "3/5 · Verifying screen redraw", "updates live snippet")
	check(view.render_target_update_mode == SubViewport.UPDATE_ONCE, "snippet-only change repaints")

	agent.snippet = "x".repeat(200)
	screen.show_agent(agent, 2, false)
	check(str(screen.get("snippet")).length() == 160, "caps snippet length at 160 chars")

	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	screen.show_agent(agent, 2, true)
	check(screen.status == "RECONNECTING" and screen.active == 0 and str(screen.get("snippet")) == "", "stale clears snippet and helpers")
	check(view.render_target_update_mode == SubViewport.UPDATE_ONCE, "stale transition repaints")

	agent.snippet = "Live again"
	screen.show_agent(agent, 1, false)
	check(str(screen.get("snippet")) == "Live again", "restores snippet when live")

	agent.freshness = "away"
	screen.show_agent(agent, 1, false)
	check(screen.status == "AWAY" and screen.active == 0 and str(screen.get("snippet")) == "", "away clears snippet and helpers")

	agent.freshness = "live"
	agent.snippet = "Before vacancy"
	screen.show_agent(agent, 1, false)
	check(str(screen.get("snippet")) == "Before vacancy", "sets snippet before vacancy")

	screen.show_agent({}, 0, false)
	check(screen.agent_name == "VACANT" and screen.status == "" and screen.active == 0 and str(screen.get("snippet")) == "", "vacant clears snippet")

	view.free()


func test_idle_screen_uses_terminal_paper_background() -> void:
	var constants: Dictionary = (IdleScreen as GDScript).get_script_constant_map()
	var paper: Variant = constants.get("PAPER")
	var matched := false
	if paper is Color:
		var color: Color = paper
		matched = color == TerminalView.PAPER
	check(matched, "matches TerminalView.PAPER (#101820)")
