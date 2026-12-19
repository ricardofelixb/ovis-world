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
	check((card.get_node("Hint") as Label).text == "G · Jump", "show jump hotkey on toast")
	check((card.get_node("Context") as Label).text == "Launch  ·  Studio", "safe workspace and machine")
	check(screen.get_visible_rect().encloses(card.get_rect()) and card.get_rect().end.y < 180, "fits above composer")
	for node: Control in hud.find_children("*", "Control", true, false):
		check(node.mouse_filter == Control.MOUSE_FILTER_IGNORE and node.focus_mode == Control.FOCUS_NONE, "passive focus " + node.name)
	check(screen.gui_get_focus_owner() == composer, "composer keeps keyboard focus")
	hud.advance(6)
	check(not card.visible and not hud.is_processing(), "toast expires without a timer left running")
	check(hud.visible and badge.visible and screen.get_visible_rect().encloses(badge.get_rect()) and badge.get_rect().end.y < 180,
		"persistent unread badge stays in top-right corner")
	check((badge.get_node("Summary") as Label).text == "2 finished" and (badge.get_node("Keycap") as Label).text == "G",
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
		hud.advance(6)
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
	hud.advance(6)
	check(badge.visible, "later receiptless finish re-arms badge")
	# Cycling orders Approval -> Needs you -> Finished and skips the currently focused agent.
	_patch([_put("a", {"needsYou":true, "pendingPrompt":true, "paneName":"Amber"}),
		_put("e", {"attention":"working", "freshness":"live", "paneName":"Echo"})])
	_patch([_put("e", {"needsYou":true})])
	hud.advance(6)
	hud.advance(6)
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
	check(session.comfort.remap("next_alert", KEY_J), "rebind jump hotkey")
	check((badge.get_node("Keycap") as Label).text == "J", "badge keycap follows rebind")
	check(session.comfort.remap("next_alert", KEY_G), "restore default jump hotkey")
	_cleanup()


func test_badge_is_compact_snug_and_fits_long_labels() -> void:
	_mount()
	screen.size = Vector2i(1536, 864)
	var badge := hud.get_node("Badge") as Control
	var summary := badge.get_node("Summary") as Label
	var keycap := badge.get_node("Keycap") as Label
	_patch([_put("a", {"finishSeen":true}), _put("b", {"attention":"done", "paneName":"Pi"})])
	hud.advance(6)
	check(badge.visible and summary.text == "Pi", "short single-agent label")
	check(badge.size.y <= 33.0 and keycap.size.y <= 21.0, "compact badge and keycap height at 1x scale")
	var short_width := badge.size.x
	check(short_width < 150.0, "short label sizes badge snugly")
	_patch([_put("b", {"paneName":"Gaze quick travel"})])
	check(summary.text == "Gaze quick travel", "17-char label is not middle-truncated")
	check(badge.size.x > short_width and badge.size.x <= 280.0, "longer label expands pill within max width")
	var text_w := summary.get_theme_font("font").get_string_size(summary.text, HORIZONTAL_ALIGNMENT_LEFT, -1, summary.get_theme_font_size("font_size")).x
	check(summary.size.x >= text_w, "badge label area fits full text without clipping")
	_patch([_put("b", {"paneName":"A very long workspace agent name beyond twenty eight chars"})])
	check(summary.text.length() <= 28 and badge.size.x <= 280.0, "overlong label caps at 28 chars and max width")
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
	hud.advance(6)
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
	hud.advance(6)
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
	hud.advance(6)
	check(card.visible and (card.get_node("Conductor") as Label).text == "Fable",
		"focused queued agent was purged and skipped")
	session.focused_agent_key = "f"
	session.focus_changed.emit("f")
	check(not card.visible, "focusing the active toast hides the card")
	_cleanup()


func test_indicator_pill_sizes_snugly_and_clamps_in_bounds() -> void:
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
	var pill := indicator.get_node("Indicator") as Control
	var target := pill.get_node("Target") as Label
	check(indicator.visible and target.text == "Pi", "short name displays in indicator")
	var short_width := pill.size.x
	check(short_width < 110.0, "short name sizes indicator pill snugly")
	var short_text_w := target.get_theme_font("font").get_string_size(
		target.text, HORIZONTAL_ALIGNMENT_LEFT, -1, target.get_theme_font_size("font_size")).x
	check(target.size.x >= short_text_w, "short label fits without clipping")
	# Typical ~17-char tab name must not truncate or clip.
	_patch([_put("b", {"paneName":"Pi Robot & Toasts"})])
	indicator.refresh(true)
	check(target.text == "Pi Robot & Toasts", "17-char tab name is not truncated")
	check(pill.size.x > short_width and pill.size.x <= 260.0, "pill widens snugly within max width")
	var tab_text_w := target.get_theme_font("font").get_string_size(
		target.text, HORIZONTAL_ALIGNMENT_LEFT, -1, target.get_theme_font_size("font_size")).x
	check(target.size.x >= tab_text_w, "17-char tab name fits without clipping")
	# 22-char tab name also stays untruncated and unclipped.
	_patch([_put("b", {"paneName":"Workspace Status Board"})])
	indicator.refresh(true)
	check(target.text == "Workspace Status Board", "22-char tab name is not truncated")
	var wide_text_w := target.get_theme_font("font").get_string_size(
		target.text, HORIZONTAL_ALIGNMENT_LEFT, -1, target.get_theme_font_size("font_size")).x
	check(pill.size.x <= 260.0 and target.size.x >= wide_text_w, "22-char tab name fits within max width")
	# Overlong name caps width safely.
	_patch([_put("b", {"paneName":"A very long workspace agent name beyond twenty eight chars"})])
	indicator.refresh(true)
	check(target.text.length() <= 28 and pill.size.x <= 260.0, "overlong name caps length and pill width")
	# Top-right direction clears active top-right toast card (including arrow reach).
	var card := hud.get_node("Card") as Control
	check(card.visible, "toast card active in top-right corner")
	desk.position = Vector3(10.0, 10.0, 0.0)
	indicator.refresh(true)
	var arrow_reach := 19.0
	check(screen.get_visible_rect().encloses(pill.get_rect()), "top-right pill stays inside viewport")
	check(pill.position.y - arrow_reach >= card.get_rect().end.y, "top-right indicator and arrow clear notice card")
	# Narrow viewport clamps pill and directional arrow cleanly inside bounds in all directions.
	hud.advance(6)
	screen.size = Vector2i(280, 360)
	var narrow_unit := minf(1.0, maxf(0.8, minf(280.0 / 300.0, 360.0 / 360.0)))
	var narrow_arrow := 19.0 * narrow_unit
	for offset: Vector3 in [Vector3(-10.0, 0.0, 0.0), Vector3(10.0, 0.0, 0.0), Vector3(0.0, 10.0, 0.0), Vector3(0.0, -10.0, 0.0)]:
		desk.position = offset
		indicator.refresh(true)
		var rect := pill.get_rect()
		check(screen.get_visible_rect().encloses(rect), "narrow viewport clamps pill for " + str(offset))
		check(rect.position.x - maxf(0.0, -indicator.direction.x) * narrow_arrow >= 0.0
			and rect.end.x + maxf(0.0, indicator.direction.x) * narrow_arrow <= screen.size.x
			and rect.position.y - maxf(0.0, -indicator.direction.y) * narrow_arrow >= 0.0
			and rect.end.y + maxf(0.0, indicator.direction.y) * narrow_arrow <= screen.size.y,
			"narrow viewport keeps arrow inside bounds for " + str(offset))
	_cleanup()
