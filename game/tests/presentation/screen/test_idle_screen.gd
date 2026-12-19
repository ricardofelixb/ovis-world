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
	agent.paneName = "Fix seated terminal resize replay"
	screen.show_agent(agent, 1, false)
	check(screen.agent_name == "FIX SEATED TERMINAL RESIZE REPLAY", "longer pane names are not truncated at 22 chars")
	var mono := IdleScreen._mono_font()
	check(screen._top_bar_title_width(mono, "F02 · D01 · 6m", false) > 1100.0, "top bar expands title width into free metadata space")
	check(screen._top_bar_title_width(mono, "F02 · D01 · 6m", true) > 820.0, "top bar uses open telemetry space for title")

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


func test_idle_screen_tracks_plan_context_model_bg_and_sorted_helpers() -> void:
	var view := _make_viewport()
	var screen := IdleScreen.new()
	view.add_child(screen)
	screen.display("OVIS WORLD", "STUDIO", "F01 / D01")

	var esc := char(27)
	var agent := {
		"key": "conv:local:orbit",
		"paneName": "Idle card polish",
		"label": "Idle card polish",
		"agentKind": "claude",
		"attention": "working",
		"freshness": "live",
		"snippet": "2/5 · Wire live card",
		"plan": {"done": 2.0, "total": 5.0, "current": "Wire live card"},
		"contextPercent": 68.0,
		"modelLabel": "  " + esc + "[32mclaude-sonnet-4-5" + esc + "[0m  ",
		"backgroundTasks": 2.0,
	}
	var helpers: Array[Dictionary] = [
		{"key": "h-idle", "label": "Scout", "agentRole": "explore", "attention": "idle", "freshness": "live"},
		{"key": "h-work", "label": "Builder", "agentRole": "implement", "attention": "working", "freshness": "live", "snippet": "Running tests"},
		{"key": "h-urgent", "label": "Auditor", "agentRole": "review", "attention": "blocked", "needsYou": true, "freshness": "live", "snippet": "Check edge case"},
		{"key": "h-prompt", "label": "Gatekeeper", "attention": "working", "pendingPrompt": true, "freshness": "live"},
		{"key": "h-away", "label": "Ghost", "attention": "working", "freshness": "away"},
	]

	screen.call("show_agent", agent, 1, false, helpers)
	var plan_val: Variant = screen.get("plan")
	var ctx_val: Variant = screen.get("context_percent")
	var model_val: Variant = screen.get("model_label")
	var bg_val: Variant = screen.get("background_tasks")
	var plan_dict: Dictionary = plan_val if plan_val is Dictionary else {}
	var ctx_int: int = ctx_val if ctx_val is int else -99
	var bg_int: int = bg_val if bg_val is int else -99
	check(plan_val is Dictionary and plan_dict == {"done": 2, "total": 5, "current": "Wire live card"}, "normalizes structured plan")
	check(ctx_int == 68, "tracks context percent")
	check(model_val is String and str(model_val) == "claude-sonnet-4-5", "sanitizes model label")
	check(bg_int == 2, "tracks background task count")

	var raw_summaries: Variant = screen.get("helper_summaries")
	var summaries: Array = raw_summaries if raw_summaries is Array else []
	check(summaries.size() == 4, "includes only live helpers")
	if summaries.size() == 4:
		var s0: Dictionary = summaries[0]
		var s1: Dictionary = summaries[1]
		var s2: Dictionary = summaries[2]
		var s3: Dictionary = summaries[3]
		check(str(s0.get("label", "")) == "Auditor" and str(s0.get("role", "")) == "review" and str(s0.get("status", "")) == "Needs input", "urgent review helper sorted first")
		check(str(s1.get("label", "")) == "Gatekeeper" and str(s1.get("status", "")) == "Approval", "urgent approval helper sorted with urgent group")
		check(str(s2.get("label", "")) == "Builder" and str(s2.get("role", "")) == "implement" and str(s2.get("snippet", "")) == "Running tests", "working helper sorted after urgent")
		check(str(s3.get("label", "")) == "Scout" and str(s3.get("role", "")) == "explore" and str(s3.get("status", "")) == "Idle", "idle helper sorted last")

	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	helpers[1].revision = 42
	screen.call("show_agent", agent, 1, false, helpers)
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "unchanged displayed fields skip repaint")

	agent.contextPercent = 0.0
	screen.call("show_agent", agent, 1, false, helpers)
	ctx_val = screen.get("context_percent")
	ctx_int = ctx_val if ctx_val is int else -99
	check(ctx_int == 0 and view.render_target_update_mode == SubViewport.UPDATE_ONCE, "0% context is preserved and repaints")

	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	agent.plan = {"done": 3, "total": 5, "current": "Render helpers"}
	screen.call("show_agent", agent, 1, false, helpers)
	plan_val = screen.get("plan")
	plan_dict = plan_val if plan_val is Dictionary else {}
	var done_val: Variant = plan_dict.get("done", -1)
	var done_int: int = done_val if done_val is int else -1
	check(done_int == 3 and view.render_target_update_mode == SubViewport.UPDATE_ONCE, "plan progress update repaints")

	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	helpers[1].snippet = "All green"
	screen.call("show_agent", agent, 1, false, helpers)
	raw_summaries = screen.get("helper_summaries")
	summaries = raw_summaries if raw_summaries is Array else []
	var updated_helper: Dictionary = summaries[2] if summaries.size() > 2 and summaries[2] is Dictionary else {}
	check(str(updated_helper.get("snippet", "")) == "All green" and view.render_target_update_mode == SubViewport.UPDATE_ONCE, "helper snippet update repaints")

	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	agent.backgroundTasks = 0
	screen.call("show_agent", agent, 1, false, helpers)
	bg_val = screen.get("background_tasks")
	bg_int = bg_val if bg_val is int else -99
	check(bg_int == 0 and view.render_target_update_mode == SubViewport.UPDATE_ONCE, "clearing background tasks repaints")

	screen.call("show_agent", agent, 1, true, helpers)
	plan_val = screen.get("plan")
	ctx_val = screen.get("context_percent")
	model_val = screen.get("model_label")
	bg_val = screen.get("background_tasks")
	raw_summaries = screen.get("helper_summaries")
	plan_dict = plan_val if plan_val is Dictionary else {"invalid": true}
	ctx_int = ctx_val if ctx_val is int else -99
	bg_int = bg_val if bg_val is int else -99
	summaries = raw_summaries if raw_summaries is Array else ["invalid"]
	check(plan_dict.is_empty() and ctx_int == -1 and model_val is String and str(model_val) == ""
		and bg_int == 0 and summaries.is_empty(), "stale clears all live metadata and helpers")

	screen.call("show_agent", agent, 1, false, helpers)
	agent.freshness = "away"
	screen.call("show_agent", agent, 1, false, helpers)
	plan_val = screen.get("plan")
	ctx_val = screen.get("context_percent")
	model_val = screen.get("model_label")
	raw_summaries = screen.get("helper_summaries")
	plan_dict = plan_val if plan_val is Dictionary else {"invalid": true}
	ctx_int = ctx_val if ctx_val is int else -99
	summaries = raw_summaries if raw_summaries is Array else ["invalid"]
	check(plan_dict.is_empty() and ctx_int == -1 and model_val is String and str(model_val) == ""
		and summaries.is_empty(), "away clears all live metadata and helpers")

	agent.freshness = "live"
	screen.call("show_agent", agent, 1, false, helpers)
	screen.call("show_agent", {}, 0, false, helpers)
	plan_val = screen.get("plan")
	ctx_val = screen.get("context_percent")
	model_val = screen.get("model_label")
	raw_summaries = screen.get("helper_summaries")
	plan_dict = plan_val if plan_val is Dictionary else {"invalid": true}
	ctx_int = ctx_val if ctx_val is int else -99
	summaries = raw_summaries if raw_summaries is Array else ["invalid"]
	check(plan_dict.is_empty() and ctx_int == -1 and model_val is String and str(model_val) == ""
		and summaries.is_empty(), "vacant clears all live metadata and helpers")

	view.free()
