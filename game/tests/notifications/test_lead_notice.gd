extends "lead_fixture.gd"

const Comfort = preload("res://core/settings/comfort.gd")
var hud := preload("res://core/interaction/lead_notice.gd").new()
var screen := SubViewport.new()
var composer := LineEdit.new()
var _cfg_path := ""


func _mount() -> void:
	_start()
	_cfg_path = "user://notice-%d.cfg" % Time.get_ticks_usec()
	session.comfort = Comfort.new(_cfg_path)
	session.add_child(screen)
	screen.size = Vector2i(280, 360)
	screen.add_child(composer)
	composer.grab_focus()
	session.comfort.values.master = 0
	session.comfort.values.captions = false
	session.reduced_motion = true
	screen.add_child(hud)
	hud.setup(session, updates)


func _cleanup() -> void:
	session.free()
	if not _cfg_path.is_empty() and FileAccess.file_exists(_cfg_path):
		DirAccess.remove_absolute(_cfg_path)
	_cfg_path = ""


func _click(pos: Vector2) -> InputEventMouseButton:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = pos
	return click


func test_notice_is_readable_keeps_focus_and_hands_off_to_badge() -> void:
	_mount()
	_patch([_put("b", {"attention":"done", "paneName":"Atlas", "label":"Other", "machineId":"id1", "workspaceLabel":"Launch"}),
		{"op":"put", "collection":"machines", "key":"id1", "value":{"name":"Studio"}}])
	var card := hud.get_node("Card") as Control
	var badge := hud.get_node("Badge") as Control
	check(hud.visible and card.visible and not badge.visible and hud.layer == 2 and card.modulate.a == 1,
		"visible above terminal even when muted, no motion")
	check((card.get_node("Conductor") as Label).text == "Atlas", "pane name first")
	check((card.get_node("Hint") as Label).text == "Ctrl+Shift+E · Jump", "show jump hotkey on toast")
	check((card.get_node("Context") as Label).text == "Launch  ·  Studio", "safe workspace and machine")
	check(screen.get_visible_rect().encloses(card.get_rect()) and card.get_rect().end.y < 180, "fits above composer")
	for node: Control in hud.find_children("*", "Control", true, false):
		check(node.mouse_filter == Control.MOUSE_FILTER_IGNORE and node.focus_mode == Control.FOCUS_NONE, "passive focus " + node.name)
	check(screen.gui_get_focus_owner() == composer, "composer keeps keyboard focus")
	hud.advance(hud.HOLD)
	check(not card.visible and not hud.is_processing(), "toast expires without a timer left running")
	check(hud.visible and badge.visible and screen.get_visible_rect().encloses(badge.get_rect()) and badge.get_rect().end.y < 180,
		"persistent unread badge stays in top-right corner")
	check((badge.get_node("Summary") as Label).text == "2 finished" and (badge.get_node("Keycap") as Label).text == "Ctrl+Shift+E",
		"badge summarizes unread finishes with hotkey")
	_cleanup()


func test_bursts_prioritize_requests_without_leaking_ids_or_stale_cards() -> void:
	_mount()
	var card := hud.get_node("Card") as Control
	var badge := hud.get_node("Badge") as Control
	var seeds := []
	for i in 8:
		seeds.append(_put(str(i), {"attention":"working"}))
	_patch(seeds)
	for i in 8:
		_patch([_put(str(i), {"attention":"done"})])
	_patch([_put("b", {"needsYou":true, "pendingPrompt":true, "paneName":"id1", "machineId":"id1",
		"workspaceLabel":"/private/path", "label":"hidden\ntext", "agentKind":"Pi"})])
	var status := hud.get_node("Card/Status") as Label
	check(status.text == "Approval" and (hud.get_node("Card/Conductor") as Label).text == "Pi", "urgent preemption and safe fallback")
	check((hud.get_node("Card/Context") as Label).text == "Workspace  ·  Machine", "never show paths or ids")
	_patch([_put("b", {"helper":true})])
	check(status.text == "Finished", "drop demoted lead")
	for i in 3:
		hud.advance(hud.HOLD)
	check(not card.visible and badge.visible, "toast queue bounded to four, badge stays for remaining unread")
	_patch([_put("a", {"needsYou":true})])
	check(hud.visible and card.visible and status.text == "Needs you", "live request")
	session.link.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	check(not hud.visible and not card.visible and not badge.visible, "clear immediately on host disconnect")
	_cleanup()


func test_clicks_cycling_receiptless_seen_and_rebind() -> void:
	_mount()
	var card := hud.get_node("Card") as Control
	var badge := hud.get_node("Badge") as Control
	var jumped: Array[String] = []
	hud.jump_requested.connect(func(key: String) -> void: jumped.append(key))
	_patch([_put("a", {"finishSeen":true}), _put("b", {"attention":"done", "paneName":"Beryl"})])
	check(card.visible and hud.next_target() == "b", "active toast is first jump target")
	check(hud.handle(_click(card.get_rect().get_center())), "clicking toast requests jump")
	check(jumped == ["b"] and screen.gui_get_focus_owner() == composer, "toast click jumps without stealing focus")
	hud.mark_jumped("b")
	check(not card.visible and badge.visible, "jumping dismisses toast and leaves badge until visited")
	check((badge.get_node("Summary") as Label).text == "Beryl", "single unread badge names conductor")
	# Visiting a receiptless done lead clears it until a later finish.
	session.focused_agent_key = "b"
	session.focus_changed.emit("b")
	check(not badge.visible and not hud.visible, "visiting receiptless finish clears badge")
	session.focused_agent_key = ""
	session.focus_changed.emit("")
	check(not badge.visible, "stays cleared after leaving desk")
	_patch([_put("b", {"attention":"working"})])
	_patch([_put("b", {"attention":"done"})])
	hud.advance(hud.HOLD)
	check(badge.visible, "later receiptless finish re-arms badge")
	# Cycling orders Approval -> Needs you -> Finished and skips the currently focused agent.
	_patch([_put("a", {"needsYou":true, "pendingPrompt":true, "paneName":"Amber"}),
		_put("e", {"attention":"working", "freshness":"live", "paneName":"Echo"})])
	_patch([_put("e", {"needsYou":true})])
	hud.advance(hud.HOLD)
	hud.advance(hud.HOLD)
	check(not card.visible and badge.visible and (badge.get_node("Summary") as Label).text == "3 waiting",
		"badge counts mixed waiting states")
	jumped.clear()
	check(hud.handle(_click(badge.get_rect().get_center())), "clicking badge requests jump")
	check(jumped == ["a"], "highest priority first")
	hud.mark_jumped("a")
	check(hud.next_target() == "e", "cycle advances to Needs you")
	hud.mark_jumped("e")
	check(hud.next_target() == "b", "cycle advances to Finished")
	hud.mark_jumped("b")
	check(hud.next_target() == "a", "cycle wraps back to top priority")
	check(hud.next_target("a") == "e", "skips currently focused agent")
	_cleanup()


func test_badge_is_compact_snug_and_fits_long_labels() -> void:
	_mount()
	screen.size = Vector2i(1536, 864)
	var badge := hud.get_node("Badge") as Control
	var summary := badge.get_node("Summary") as Label
	var keycap := badge.get_node("Keycap") as Label
	_patch([_put("a", {"finishSeen":true}), _put("b", {"attention":"done", "paneName":"Pi"})])
	hud.advance(hud.HOLD)
	check(badge.visible and summary.text == "Pi", "short single-agent label")
	check(badge.size.y <= 33.0 and keycap.size.y <= 21.0, "compact badge and keycap height at 1x scale")
	var short_width := badge.size.x
	check(short_width < 180.0, "short label sizes badge snugly")
	_patch([_put("b", {"paneName":"Fix seated terminal resize replay"})])
	check(summary.text == "Fix seated terminal resize replay", "33-char label is not middle-truncated")
	check(badge.size.x > short_width and badge.size.x <= 420.0, "longer label expands pill within max width")
	var text_w := summary.get_theme_font("font").get_string_size(summary.text, HORIZONTAL_ALIGNMENT_LEFT, -1, summary.get_theme_font_size("font_size")).x
	check(summary.size.x >= text_w, "badge label area fits full text without clipping")
	_patch([_put("b", {"paneName":"A very long workspace agent name beyond forty characters here"})])
	check(summary.text.length() <= 40 and badge.size.x <= 420.0, "overlong label caps at 40 chars and max width")
	screen.size = Vector2i(280, 360)
	check(screen.get_visible_rect().encloses(badge.get_rect()), "narrow viewport clamps badge cleanly")
	_cleanup()


func test_suppresses_toasts_for_focused_agent_and_keeps_other_alerts() -> void:
	_mount()
	var card := hud.get_node("Card") as Control
	var badge := hud.get_node("Badge") as Control
	var jumped: Array[String] = []
	hud.jump_requested.connect(func(key: String) -> void: jumped.append(key))
	_patch([_put("a", {"finishSeen":true}), _put("e", {"attention":"working", "freshness":"live", "paneName":"Echo"})])
	session.focused_agent_key = "b"
	session.focus_changed.emit("b")
	# All three alert kinds on the focused agent stay silent.
	_patch([_put("b", {"attention":"done", "finish":{"epoch":"f", "id":1}, "finishSeen":false, "paneName":"Beryl"})])
	check(not card.visible and not badge.visible, "focused receipted finish does not pop toast")
	_patch([_put("b", {"attention":"blocked", "needsYou":true})])
	check(not card.visible and not badge.visible, "focused needs-you does not pop toast")
	_patch([_put("b", {"attention":"approval", "pendingPrompt":true})])
	check(not card.visible and not badge.visible, "focused approval does not pop toast")
	# Reset focused agent, then trigger simultaneous alerts for focused and unfocused agents.
	_patch([_put("b", {"attention":"working", "needsYou":false, "pendingPrompt":false})])
	_patch([_put("b", {"attention":"approval", "needsYou":true, "pendingPrompt":true}),
		_put("e", {"attention":"done", "finish":{"epoch":"e", "id":1}, "finishSeen":false})])
	check(card.visible and (card.get_node("Conductor") as Label).text == "Echo",
		"simultaneous alert for another agent still displays toast")
	check(hud.handle(_click(card.get_rect().get_center()), true, "b"), "other-agent toast remains clickable")
	check(jumped == ["e"], "clicking other-agent toast requests jump")
	hud.mark_jumped("e")
	check(not card.visible and badge.visible and (badge.get_node("Summary") as Label).text == "Echo",
		"badge tracks unfocused waiting agent cleanly")
	check(hud.next_target("b") == "e", "cycle targets unfocused agent")
	_cleanup()


func test_live_watch_does_not_mark_a_finish_seen_while_away() -> void:
	_mount()
	_patch([_put("a", {"finishSeen":true})])
	session.focused_agent_key = "b"
	session.focus_changed.emit("b")
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_patch([_put("b", {"attention":"done", "paneName":"Beryl"})])
	var card := hud.get_node("Card") as Control
	check(session.focused_agent_key == "b" and card.visible, "a live background watch does not suppress its finish toast")
	hud.advance(hud.HOLD)
	var badge := hud.get_node("Badge") as Control
	check(not card.visible and badge.visible, "finish moves to the badge if the toast expires while away")
	var click := _click(badge.get_rect().get_center())
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	check(not badge.visible and not hud.handle(click, true, "b"), "return hides the ineligible badge and leaves its click alone")
	check(hud.waiting_count() == 1, "return does not mark a receiptless finish seen")
	session.focused_agent_key = ""
	session.focus_changed.emit("")
	check(badge.visible and hud.waiting_count() == 1, "the finish is still unread on leaving the desk")
	session.focused_agent_key = "b"
	session.focus_changed.emit("b")
	check(hud.waiting_count() == 0, "a deliberate foreground visit marks it seen")
	_cleanup()


func test_standing_visit_clears_receiptless_finish_only_in_foreground() -> void:
	_mount()
	_patch([_put("a", {"finishSeen":true}), _put("b", {"attention":"done", "paneName":"Beryl"})])
	hud.advance(hud.HOLD)
	var badge := hud.get_node("Badge") as Control
	check(badge.visible and hud.waiting_count() == 1, "unvisited receiptless finish stays in badge")
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	hud.mark_visited("b")
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	check(badge.visible and hud.waiting_count() == 1, "blurred visit never clears receiptless finish")
	hud.mark_visited("b", true)
	check(not badge.visible and hud.waiting_count() == 0 and session.focused_agent_key.is_empty(),
		"standing jump or voice engagement clears receiptless finish without sitting")
	_patch([_put("a", {"needsYou":true, "pendingPrompt":true, "paneName":"Amber"})])
	var card := hud.get_node("Card") as Control
	check(card.visible, "approval toast opens for Amber")
	hud.mark_visited("a", true)
	check(card.visible and hud.waiting_count() == 1, "standing acknowledgment keeps pending approval toast visible")
	_patch([_put("a", {"needsYou":false, "pendingPrompt":false})])
	_patch([_put("b", {"attention":"working"})])
	_patch([_put("b", {"attention":"done"})])
	hud.advance(hud.HOLD)
	check(badge.visible and hud.waiting_count() == 1, "a later receiptless finish re-arms the badge")
	_cleanup()


func test_focused_receiptless_finish_stays_cleared_and_rearms() -> void:
	_mount()
	var card := hud.get_node("Card") as Control
	var badge := hud.get_node("Badge") as Control
	_patch([_put("a", {"finishSeen":true})])
	session.focused_agent_key = "b"
	session.focus_changed.emit("b")
	_patch([_put("b", {"attention":"done", "paneName":"Beryl"})])
	check(not card.visible and not badge.visible, "focused receiptless finish suppresses toast and badge")
	session.focused_agent_key = ""
	session.focus_changed.emit("")
	check(not card.visible and not badge.visible, "departing does not surface unread badge for focused receiptless finish")
	_patch([_put("b", {"attention":"working"})])
	_patch([_put("b", {"attention":"done"})])
	check(card.visible and (card.get_node("Conductor") as Label).text == "Beryl",
		"later unfocused receiptless finish pops toast")
	hud.advance(hud.HOLD)
	check(not card.visible and badge.visible and (badge.get_node("Summary") as Label).text == "Beryl",
		"later unfocused receiptless finish re-arms badge")
	_cleanup()


func test_focus_purges_queued_toasts_behind_active() -> void:
	_mount()
	var card := hud.get_node("Card") as Control
	_patch([_put("a", {"finishSeen":true}),
		_put("e", {"attention":"working", "freshness":"live", "paneName":"Echo"}),
		_put("f", {"attention":"working", "freshness":"live", "paneName":"Fable"})])
	_patch([_put("e", {"attention":"blocked", "needsYou":true})])
	_patch([_put("b", {"attention":"blocked", "needsYou":true, "paneName":"Beryl"})])
	_patch([_put("f", {"attention":"done"})])
	check(card.visible and (card.get_node("Conductor") as Label).text == "Echo", "first toast is active")
	# Focus the second queued agent while the first toast is still showing.
	session.focused_agent_key = "b"
	session.focus_changed.emit("b")
	check(card.visible and (card.get_node("Conductor") as Label).text == "Echo",
		"active toast for another agent stays visible")
	hud.advance(hud.HOLD)
	check(card.visible and (card.get_node("Conductor") as Label).text == "Fable",
		"focused queued agent was purged and skipped")
	session.focused_agent_key = "f"
	session.focus_changed.emit("f")
	check(not card.visible, "focusing the active toast hides the card")
	_cleanup()


func test_indicator_arrow_positions_colors_and_clamps_in_bounds() -> void:
	_mount()
	screen.size = Vector2i(1536, 864)
	var binder := preload("res://core/presentation/desk_binder.gd").new()
	binder.set_process(false)
	var indicator := preload("res://core/interaction/alert_indicator.gd").new()
	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 1.35, 0.0)
	screen.add_child(camera)
	screen.add_child(binder)
	screen.add_child(binder.board)
	screen.add_child(binder.rack)
	for i in 2:
		var station := preload("res://core/presentation/desk_binder.gd").Station.new()
		station.slot = Node3D.new()
		screen.add_child(station.slot)
		binder.stations.append(station)
	screen.add_child(indicator)
	indicator.setup(session, binder, hud, camera)
	_patch([_put("a", {"finishSeen":true}), _put("b", {"attention":"done", "paneName":"Pi"})])
	binder.seating.reconcile(session.mirror.agents)
	var desk := binder.desk_for_agent("b")
	check(desk != null, "seated desk exists for unread lead")
	desk.position = Vector3(-10.0, 0.0, 0.0)
	indicator.refresh(true)
	var arrow := indicator.get_node("Indicator") as Control
	check(indicator.visible and indicator.target_key == "b", "arrow-only indicator targets offscreen lead")
	check(arrow.get_node_or_null("Target") == null and arrow.get_child_count() == 0,
		"arrow-only indicator removes text label and banner children")
	check(arrow.mouse_filter == Control.MOUSE_FILTER_IGNORE and arrow.focus_mode == Control.FOCUS_NONE,
		"indicator remains passive")
	check(arrow.size.x == arrow.size.y and arrow.size.x <= 40.0,
		"indicator uses compact square draw bounds at 1x scale")
	check(indicator.direction.is_equal_approx(Vector2.LEFT)
		and indicator.indicator_position.x < screen.size.x * 0.1
		and arrow.get_rect().get_center().is_equal_approx(indicator.indicator_position),
		"arrow control is centered on indicator_position near target edge")
	check(indicator.accent == hud.ACCENTS[0], "finished lead uses mint accent")
	var base_size := arrow.size
	# Long agent names must not inflate the arrow-only control.
	_patch([_put("b", {"paneName":"A very long workspace agent name beyond twenty eight chars"})])
	indicator.refresh(true)
	check(arrow.size == base_size, "arrow control size stays independent of agent label length")
	# Priority colors follow Notice.ACCENTS (needs you -> gold, approval -> coral/amber).
	_patch([_put("b", {"needsYou":true})])
	indicator.refresh(true)
	check(indicator.accent == hud.ACCENTS[1], "needs-you lead uses warm gold accent")
	_patch([_put("b", {"pendingPrompt":true})])
	indicator.refresh(true)
	check(indicator.accent == hud.ACCENTS[2], "approval lead uses coral/amber accent")
	# Top-right direction clears active top-right toast card.
	var card := hud.get_node("Card") as Control
	check(card.visible, "toast card active in top-right corner")
	desk.position = Vector3(10.0, 10.0, 0.0)
	indicator.refresh(true)
	check(screen.get_visible_rect().encloses(arrow.get_rect()), "top-right arrow stays inside viewport")
	check(not arrow.get_rect().intersects(hud.occupied_rect())
		and arrow.get_rect().position.y >= hud.occupied_rect().end.y,
		"top-right arrow clears active toast card")
	# Top-right direction also clears persistent unread badge after toast expires.
	hud.advance(hud.HOLD)
	var badge := hud.get_node("Badge") as Control
	check(not card.visible and badge.visible, "unread badge active in top-right corner")
	desk.position = Vector3(10.0, 5.8, 0.0)
	indicator.refresh(true)
	check(screen.get_visible_rect().encloses(arrow.get_rect()), "arrow near badge stays inside viewport")
	check(not arrow.get_rect().intersects(hud.occupied_rect())
		and arrow.get_rect().position.y >= hud.occupied_rect().end.y,
		"top-right arrow clears persistent unread badge")
	# Narrow viewport clamps the arrow control and polygon strictly inside bounds in all directions.
	screen.size = Vector2i(280, 360)
	var offsets := [
		Vector3(-10.0, 0.0, 0.0), Vector3(10.0, 0.0, 0.0),
		Vector3(0.0, 10.0, 0.0), Vector3(0.0, -10.0, 0.0),
		Vector3(10.0, 10.0, 0.0), Vector3(-10.0, 10.0, 0.0),
		Vector3(10.0, -10.0, 0.0), Vector3(-10.0, -10.0, 0.0),
	]
	for offset: Vector3 in offsets:
		desk.position = offset
		indicator.refresh(true)
		var rect := arrow.get_rect()
		check(screen.get_visible_rect().encloses(rect), "narrow viewport clamps arrow control for " + str(offset))
		check(not rect.intersects(hud.occupied_rect()), "narrow viewport arrow clears badge for " + str(offset))
	indicator.refresh(false)
	check(not indicator.visible and indicator.target_key.is_empty(), "indicator hides when not roaming")
	_cleanup()


func test_hiding_machine_clears_active_toast_badge_and_next_target() -> void:
	_mount()
	var card := hud.get_node("Card") as Control
	var badge := hud.get_node("Badge") as Control
	_patch([
		_put("a", {"machineId":"m1", "finishSeen":true}),
		_put("b", {"machineId":"m2", "needsYou":true, "paneName":"Beryl"}),
		{"op":"put", "collection":"machines", "key":"m1", "value":{"name":"Sky"}},
		{"op":"put", "collection":"machines", "key":"m2", "value":{"name":"West"}},
	])
	check(card.visible and hud.next_target() == "b" and hud.waiting_count() == 1, "active toast and waiting entry for m2")
	session.comfort.set_machine_hidden("m2", true)
	check(not card.visible and not badge.visible and not hud.visible, "hiding m2 immediately clears active toast and badge")
	check(hud.next_target().is_empty() and hud.waiting_count() == 0 and not hud.has_pending_alert(),
		"hidden machine excluded from next_target and waiting counts")
	_patch([_put("b", {"pendingPrompt":true})])
	check(not card.visible and not badge.visible and hud.waiting_count() == 0, "new alerts on hidden m2 stay muted")
	session.comfort.set_machine_hidden("m2", false)
	check(not card.visible and badge.visible and hud.next_target() == "b" and hud.waiting_count() == 1,
		"unhiding restores still-waiting badge without replaying a toast")
	_cleanup()
