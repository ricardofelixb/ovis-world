extends CanvasLayer

signal jump_requested(agent_key: String)
signal finish_announced(agent_key: String)

const SessionState = preload("res://core/session.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const Updates = preload("lead_updates.gd")
const PRIORITY := [Updates.FINISHED, Updates.NEEDS, Updates.APPROVAL]
const ACCENTS := [Color("89e6c4"), Color("ffda92"), Color("ffb480")]
const LIMIT := 4
const HOLD := 6.5

var _session: SessionState
var _updates: Updates
var _binder: Binder
var _queue: Array[Dictionary] = []
var _waiting: Array[Dictionary] = []
var _alert_order: Dictionary[String, int] = {}
var _seen_receiptless: Dictionary[String, bool] = {}
var _serial := 0
var _last_jumped := ""
var _age := 0.0
var _preview_wait := 0.0
var _unit := 1.0
var _accent := ACCENTS[0]
var _badge_accent := ACCENTS[0]
var _hover_card := false
var _hover_badge := false

var _card := Control.new()
var _glass := UiTheme.box(UiTheme.GLASS, UiTheme.GLASS_BORDER, 0, 1, 0, Color("03090f77"))
var _status := Label.new()
var _hint := Label.new()
var _hero := Label.new()
var _reply := Label.new()
var _context := Label.new()

var _badge := Control.new()
var _badge_box := UiTheme.box(Color("101922ec"), UiTheme.GLASS_BORDER, 0, 1, 0, UiTheme.SHADOW)
var _cap_box := UiTheme.box(Color.TRANSPARENT, UiTheme.GLASS_BORDER, 0, 1)
var _badge_label := Label.new()
var _badge_key := Label.new()


func setup(session: SessionState, updates: Updates, binder: Binder = null) -> void:
	_session = session
	_updates = updates
	_binder = binder
	layer = 2
	_clear()
	_card.name = "Card"
	_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card.focus_mode = Control.FOCUS_NONE
	_card.auto_translate_mode = AUTO_TRANSLATE_MODE_DISABLED
	UiTheme.apply(_card)
	add_child(_card)
	_card.draw.connect(_draw_glass)
	_label(_card, _status, "Status", Color.WHITE, 0.58)
	_label(_card, _hint, "Hint", Color("d8e4e8"), 0.32)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_label(_card, _hero, "Conductor", Color("fff5e0"), 0.64)
	_label(_card, _reply, "Reply", Color("e1ebef"), 0.14)
	_reply.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reply.max_lines_visible = 3
	_label(_card, _context, "Context", Color("c6d3d9"), 0.14)

	_badge.name = "Badge"
	_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_badge.focus_mode = Control.FOCUS_NONE
	_badge.auto_translate_mode = AUTO_TRANSLATE_MODE_DISABLED
	UiTheme.apply(_badge)
	_badge.hide()
	add_child(_badge)
	_badge.draw.connect(_draw_badge)
	_label(_badge, _badge_label, "Summary", Color("fff5e0"), 0.45)
	_label(_badge, _badge_key, "Keycap", Color("fff5e0"), 0.58)
	_badge_key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	if _binder:
		_binder.preview_changed.connect(_preview_changed)
	updates.updated.connect(_updated)
	updates.cleared.connect(_clear)
	# A mirror patch arrives before Updates has classified its edges. Only
	# rebuild the badge after _updated has reserved pending finishes.
	session.link.received.connect(_baseline)
	session.link.state_changed.connect(_sync_waiting)
	session.focus_changed.connect(_focus_changed)
	session.input_focus_changed.connect(_on_input_focus_changed)
	get_viewport().size_changed.connect(_layout)
	session.comfort.changed.connect(_comfort_changed)
	_sync_waiting()


func _on_input_focus_changed(_active: bool) -> void:
	_update_badge()


func _exit_tree() -> void:
	var viewport := get_viewport()
	if viewport and viewport.size_changed.is_connected(_layout):
		viewport.size_changed.disconnect(_layout)
	if _session:
		if _session.link.received.is_connected(_baseline):
			_session.link.received.disconnect(_baseline)
		if _session.link.state_changed.is_connected(_sync_waiting):
			_session.link.state_changed.disconnect(_sync_waiting)
		if _session.focus_changed.is_connected(_focus_changed):
			_session.focus_changed.disconnect(_focus_changed)
		if _session.input_focus_changed.is_connected(_on_input_focus_changed):
			_session.input_focus_changed.disconnect(_on_input_focus_changed)
		if _session.comfort.changed.is_connected(_comfort_changed):
			_session.comfort.changed.disconnect(_comfort_changed)


func _label(parent: Control, label: Label, id: String, ink: Color, weight: float) -> void:
	label.name = id
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.focus_mode = Control.FOCUS_NONE
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.clip_text = true
	label.max_lines_visible = 1
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS_FORCE
	var font := FontVariation.new()
	font.variation_embolden = weight
	label.add_theme_font_override("font", font)
	label.add_theme_color_override("font_color", ink)
	parent.add_child(label)


func _hotkey_text() -> String:
	return "Ctrl+Shift+E"


func _comfort_changed() -> void:
	var removed_active := false
	for i in range(_queue.size() - 1, -1, -1):
		if not _relevant(_queue[i]):
			if i == 0:
				removed_active = true
			_queue.remove_at(i)
	if removed_active:
		_present()
	_sync_waiting()
	_layout()


func _baseline(frame: Dictionary) -> void:
	if frame.type in ["world.snapshot", "link.state"]:
		_sync_waiting()


func _clear() -> void:
	_queue.clear()
	_waiting.clear()
	_seen_receiptless.clear()
	_last_jumped = ""
	_hover_card = false
	_hover_badge = false
	_hide_card()
	_badge.hide()
	hide()


func _kind_for(agent: Dictionary) -> String:
	if not Updates.lead(agent):
		return ""
	if agent.get("pendingPrompt", false):
		return Updates.APPROVAL
	if agent.get("needsYou", false):
		return Updates.NEEDS
	if agent.get("attention") == "done" and not agent.get("finishSeen", false):
		return Updates.FINISHED
	return ""


func _relevant(item: Dictionary) -> bool:
	var agent: Dictionary = _session.mirror.agents.get(item.key, {})
	if not Updates.lead(agent) or _session.is_agent_hidden(agent):
		return false
	match item.kind:
		Updates.APPROVAL: return agent.get("pendingPrompt", false)
		Updates.NEEDS: return agent.get("needsYou", false)
		_:
			if not item.presented and item.has("finish") and item.finish != _binder.finish_token(str(item.key)):
				return false
			return agent.get("attention") == "done" and not agent.get("finishSeen", false) and not _seen_receiptless.has(item.key)


func mark_visited(key: String, finished_only := false) -> void:
	if key.is_empty() or not _session.has_input_focus:
		return
	var agent: Dictionary = _session.mirror.agents.get(key, {})
	if Updates.lead(agent) and agent.get("attention") == "done" \
		and not agent.get("finish") and not agent.get("finishSeen", false):
		_seen_receiptless[key] = true
	var removed_active: bool = not _queue.is_empty() and str(_queue[0].key) == key \
		and (not finished_only or str(_queue[0].kind) == Updates.FINISHED)
	for i in range(_queue.size() - 1, -1, -1):
		if str(_queue[i].key) == key and (not finished_only or str(_queue[i].kind) == Updates.FINISHED):
			_queue.remove_at(i)
	if removed_active:
		_present()
	_sync_waiting()


func _focus_changed(key: String) -> void:
	if not key.is_empty() and _session.has_input_focus:
		mark_visited(key)
	else:
		_update_badge()


func _updated(_previous: Dictionary, alerts: Dictionary) -> void:
	var focus := _session.focused_agent_key if _session.has_input_focus else ""
	var current: String = "" if _queue.is_empty() else str(_queue[0].key)
	for i in range(_queue.size() - 1, -1, -1):
		if alerts.has(_queue[i].key) or not _relevant(_queue[i]):
			_queue.remove_at(i)
	# Stable within each priority; an urgent request can interrupt a finish.
	for key: String in alerts:
		_serial += 1
		_alert_order[key] = _serial
		var kind: String = alerts[key]
		if key == focus:
			var row: Dictionary = _session.mirror.agents.get(key, {})
			if kind == Updates.FINISHED:
				finish_announced.emit(key)
			if kind == Updates.FINISHED and not row.get("finish") and not row.get("finishSeen", false):
				_seen_receiptless[key] = true
			else:
				_seen_receiptless.erase(key)
			continue
		_seen_receiptless.erase(key)
		var priority := PRIORITY.find(kind)
		var index := 0
		while index < _queue.size() and priority <= _queue[index].priority:
			index += 1
		var item := {"key":key, "kind":kind, "priority":priority, "presented":false}
		if _binder and kind == Updates.FINISHED:
			var token := _binder.finish_token(key)
			if not token.is_empty():
				item.finish = token
		_queue.insert(index, item)
		if _queue.size() > LIMIT:
			var dropped: Dictionary = _queue.pop_back()
			# Like focused leads, overflow keeps its cue even without a toast.
			if dropped.kind == Updates.FINISHED and not dropped.presented:
				finish_announced.emit(dropped.key)
	if _queue.is_empty() or str(_queue[0].key) != current or alerts.has(current):
		_present()
	else:
		_validate_reply()
	_sync_waiting()


func _sync_waiting() -> void:
	if not _updates or not _updates.live():
		_clear()
		return
	var agents := _session.mirror.agents
	for key: String in _seen_receiptless.keys():
		var row: Dictionary = agents.get(key, {})
		if row.is_empty() or row.get("attention") != "done" or row.get("finish") or row.get("finishSeen", false):
			_seen_receiptless.erase(key)
	var list: Array[Dictionary] = []
	for key: String in agents:
		var row: Dictionary = agents[key]
		if _session.is_agent_hidden(row):
			continue
		var kind := _kind_for(row)
		if kind.is_empty():
			continue
		if kind == Updates.FINISHED and _seen_receiptless.has(key):
			continue
		var priority := PRIORITY.find(kind)
		var order: int = _alert_order.get(key, 0)
		var changed_at := 0
		var raw_changed: Variant = row.get("changedAt", 0)
		if raw_changed is int:
			changed_at = raw_changed
		elif raw_changed is float:
			var raw_float: float = raw_changed
			changed_at = roundi(raw_float)
		list.append({"key":key, "kind":kind, "priority":priority, "order":order, "changed_at":changed_at})
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ap: int = a.priority
		var bp: int = b.priority
		if ap != bp:
			return ap > bp
		var ao: int = a.order
		var bo: int = b.order
		if ao != bo:
			return ao > bo
		var ac: int = a.changed_at
		var bc: int = b.changed_at
		if ac != bc:
			return ac > bc
		return str(a.key) < str(b.key))
	_waiting = list
	_update_badge()


func waiting_entries(exclude_key := "") -> Array[Dictionary]:
	if _waiting.is_empty():
		return []
	var pending := {}
	for item in _queue:
		if item.kind == Updates.FINISHED and not item.presented:
			pending[item.key] = true
	var result: Array[Dictionary] = []
	for item: Dictionary in _waiting:
		if str(item.key) != exclude_key and not pending.has(item.key):
			result.append(item)
	return result


func waiting_count(exclude_key := "") -> int:
	return waiting_entries(exclude_key).size()


func has_pending_alert(exclude_key := "") -> bool:
	for item: Dictionary in _waiting:
		if str(item.key) != exclude_key:
			return true
	return false


func next_target(exclude_key := "") -> String:
	if _card.visible and not _queue.is_empty():
		var shown := str(_queue[0].key)
		if shown != exclude_key and _relevant(_queue[0]):
			return shown
	var list := waiting_entries(exclude_key)
	if list.is_empty():
		return ""
	if not _last_jumped.is_empty() and list.size() > 1:
		for i in list.size():
			if str(list[i].key) == _last_jumped:
				return str(list[(i + 1) % list.size()].key)
	return str(list[0].key)


func mark_jumped(key: String) -> void:
	_last_jumped = key
	if _card.visible and not _queue.is_empty() and str(_queue[0].key) == key:
		_dismiss_current()


func refresh_floor() -> void:
	_update_badge()


func occupied_rect() -> Rect2:
	if _card.visible:
		return _card.get_rect()
	if _badge.visible:
		return _badge.get_rect()
	return Rect2()


func _dismiss_current() -> void:
	if _queue.is_empty():
		return
	_queue.pop_front()
	_present()
	_update_badge()


func _hide_card() -> void:
	_card.hide()
	_reply.hide()
	_reply.text = ""
	_hover_card = false
	_preview_wait = 0.0
	if _binder:
		_binder.prioritize_finish()
	set_process(false)


func _present() -> void:
	_hide_card()
	if _queue.is_empty():
		return
	var item := _queue[0]
	if item.has("finish") and not item.presented:
		var token: Array = item.finish
		_preview_wait = _binder.prioritize_finish(str(item.key), token)
		if _preview_wait > 0:
			set_process(true)
			return
	_show_card()


func _show_card(timed_out := false) -> void:
	var item := _queue[0]
	if item.has("finish"):
		_binder.prioritize_finish()
		var token: Array = item.finish
		var text := _binder.finish_reply(str(item.key), token)
		if not item.presented:
			item.reply = "" if timed_out else text
		if item.reply == text:
			_reply.text = text
			_reply.visible = not text.is_empty()
	_preview_wait = 0.0
	var row: Dictionary = _session.mirror.agents[item.key]
	var machine: Dictionary = _session.mirror.machines.get(row.get("machineId"), {})
	var workspace := Board.display_name(row.get("workspaceLabel"), row)
	var pc := Board.display_name(machine.get("name"), row)
	_hero.text = Board.agent_label(row)
	_status.text = str(item.kind)
	_hint.text = "%s · Jump" % _hotkey_text()
	var priority: int = item.priority
	_accent = ACCENTS[priority]
	_status.add_theme_color_override("font_color", _accent)
	_context.text = "%s  ·  %s" % [Board._short(workspace, 26) if workspace else "Workspace",
		Board._short(pc, 18) if pc else "Machine"]
	_age = 0.0
	_badge.hide()
	_hover_badge = false
	_card.show()
	show()
	_layout()
	set_process(true)
	if item.kind == Updates.FINISHED and not item.presented:
		item.presented = true
		finish_announced.emit(item.key)


func _preview_changed(key: String) -> void:
	if _queue.is_empty() or key != _queue[0].key:
		return
	if _preview_wait > 0:
		var token: Array = _queue[0].finish
		if _binder.prioritize_finish(key, token) == 0:
			_show_card()
	else:
		_validate_reply()


# A later read can withdraw an answer, never fill or restart the toast.
func _validate_reply() -> void:
	if not _reply.visible:
		return
	var item := _queue[0]
	var token: Array = item.finish
	if _reply.text != _binder.finish_reply(str(item.key), token):
		item.reply = ""
		_reply.text = ""
		_reply.hide()
		_layout()


func _update_badge() -> void:
	if _card.visible:
		_badge.hide()
		_hover_badge = false
		show()
		return
	var focus := _session.focused_agent_key if _session.has_input_focus else ""
	var list := waiting_entries(focus)
	if list.is_empty():
		_badge.hide()
		_hover_badge = false
		hide()
		return
	var top := list[0]
	var top_priority: int = top.priority
	var next_accent: Color = ACCENTS[top_priority]
	var next_key := _hotkey_text()
	var next_label := ""
	if list.size() == 1:
		var row: Dictionary = _session.mirror.agents.get(top.key, {})
		var label := Board._short(Board.agent_label(row), Board.AGENT_LABEL_LIMIT)
		var prefix := ""
		if _binder:
			var place := _binder.seating.location(str(top.key))
			if place.x > 0 and place.x != _binder.current_floor:
				prefix = "F%02d · " % place.x
		next_label = prefix + label
	else:
		var all_done := true
		for entry: Dictionary in list:
			if str(entry.kind) != Updates.FINISHED:
				all_done = false
				break
		next_label = "%d %s" % [list.size(), "finished" if all_done else "waiting"]
	if _badge.visible and visible and _badge_accent == next_accent \
		and _badge_key.text == next_key and _badge_label.text == next_label:
		return
	_badge_accent = next_accent
	_badge_key.text = next_key
	_badge_label.text = next_label
	_badge.show()
	show()
	_layout()


func handle(event: InputEvent, allow_click := true, exclude_key := "") -> bool:
	if not visible or not allow_click:
		if _hover_card or _hover_badge:
			_hover_card = false
			_hover_badge = false
			_card.queue_redraw()
			_badge.queue_redraw()
		return false
	if event is InputEventMouseMotion:
		var pos := (event as InputEventMouseMotion).position
		var card_hit := _card.visible and _card.get_rect().has_point(pos)
		var badge_hit := _badge.visible and _badge.get_rect().has_point(pos)
		if card_hit != _hover_card:
			_hover_card = card_hit
			_card.queue_redraw()
		if badge_hit != _hover_badge:
			_hover_badge = badge_hit
			_badge.queue_redraw()
		return false
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index == MOUSE_BUTTON_LEFT and mouse.pressed:
			var pos := mouse.position
			if _card.visible and _card.get_rect().has_point(pos) and not _queue.is_empty():
				var key := str(_queue[0].key)
				if key == exclude_key:
					_dismiss_current()
				elif _relevant(_queue[0]):
					jump_requested.emit(key)
				return true
			if _badge.visible and _badge.get_rect().has_point(pos):
				var key := next_target(exclude_key)
				if not key.is_empty():
					jump_requested.emit(key)
				return true
	return false


func _process(delta: float) -> void:
	advance(delta)


func advance(delta: float) -> void:
	if _preview_wait > 0:
		_preview_wait -= delta
		if _preview_wait <= 0:
			_show_card(true)
		return
	if not _card.visible:
		return
	_age += delta
	if _age >= HOLD:
		_dismiss_current()
	else:
		_fade()


func _fade() -> void:
	_card.modulate.a = 1.0 if _session.reduced_motion else smoothstep(0, 0.16, _age) * smoothstep(0, 0.36, HOLD - _age)


func _layout() -> void:
	if not visible or not is_inside_tree():
		return
	var view := get_viewport().get_visible_rect().size
	var scale := _session.comfort.number("card_scale") / 100.0
	_unit = minf(scale * maxf(1, minf(view.x / 1536, view.y / 864)), maxf(0.8, minf(view.x / 300, view.y / 360)))
	var inset := roundf(minf(view.x / 28, 22 * _unit))
	if _card.visible:
		_card.size = Vector2(minf(432 * _unit, view.x - 2 * inset), 102 * _unit).round()
		_card.position = Vector2(view.x - inset - _card.size.x, inset)
		_glass.shadow_size = roundi(10 * _unit)
		var hint_font_size := roundi(12 * _unit)
		_hint.add_theme_font_size_override("font_size", hint_font_size)
		var hint_text_w := _hint.get_theme_font("font").get_string_size(
			_hint.text, HORIZONTAL_ALIGNMENT_LEFT, -1, hint_font_size).x
		var max_hint_w := maxf(92 * _unit, _card.size.x - 160 * _unit)
		var hint_width := clampf(ceilf(hint_text_w + 6 * _unit), 92 * _unit, max_hint_w)
		_place(_status, 14, 10, 22, hint_width + 6 * _unit)
		_hint.position = Vector2(_card.size.x - 15 * _unit - hint_width, 10 * _unit).round()
		_hint.size = Vector2(hint_width, 22 * _unit).round()
		_place(_hero, 21, 32, 33)
		_place(_context, 14, 67, 22)
		if _reply.visible:
			_place(_reply, 16, 67, 72)
			var lines := mini(_reply.get_line_count(), _reply.max_lines_visible)
			_reply.size.y = lines * _reply.get_line_height() + (lines - 1) * _reply.get_theme_constant("line_spacing")
			var extra := _reply.size.y + roundf(7 * _unit)
			_context.position.y += extra
			_card.size.y += extra
		_card.queue_redraw()
		_fade()
	if _badge.visible:
		var badge_height := roundf(32 * _unit)
		var key_font_size := roundi(11 * _unit)
		var label_font_size := roundi(12 * _unit)
		_badge_key.add_theme_font_size_override("font_size", key_font_size)
		_badge_label.add_theme_font_size_override("font_size", label_font_size)
		var key_text_w := _badge_key.get_theme_font("font").get_string_size(
			_badge_key.text, HORIZONTAL_ALIGNMENT_LEFT, -1, key_font_size).x
		var key_w := ceilf(maxf(22 * _unit, key_text_w + 10 * _unit))
		var key_h := roundf(20 * _unit)
		var label_x := roundf(28 * _unit)
		var gap := roundf(8 * _unit)
		var right_pad := roundf(7 * _unit)
		var text_w := ceilf(_badge_label.get_theme_font("font").get_string_size(
			_badge_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label_font_size).x)
		var max_width := minf(420 * _unit, view.x - 2 * inset)
		var badge_width := floorf(minf(max_width, label_x + text_w + 2.0 + gap + key_w + right_pad))
		_badge.size = Vector2(badge_width, badge_height).round()
		_badge.position = Vector2(view.x - inset - _badge.size.x, inset)
		_badge_box.shadow_size = roundi(6 * _unit)
		_badge_key.position = Vector2(_badge.size.x - right_pad - key_w, (_badge.size.y - key_h) * 0.5).round()
		_badge_key.size = Vector2(key_w, key_h).round()
		_badge_label.position = Vector2(label_x, 0).round()
		_badge_label.size = Vector2(maxf(1.0, _badge_key.position.x - label_x - gap), _badge.size.y).round()
		_badge.queue_redraw()


func _place(label: Label, points: int, top: int, height: int, right_pad := 0.0) -> void:
	label.add_theme_font_size_override("font_size", roundi(points * _unit))
	label.position = (Vector2(76, top) * _unit).round()
	label.size = Vector2(maxf(1, _card.size.x - 91 * _unit - right_pad), height * _unit).round()


func _draw_glass() -> void:
	_glass.border_color = Color(_accent, 0.92) if _hover_card else UiTheme.GLASS_BORDER
	_card.draw_style_box(_glass, Rect2(Vector2.ZERO, _card.size))
	_card.draw_set_transform(Vector2(38, 51) * _unit, 0, Vector2.ONE * _unit)
	_card.draw_circle(Vector2.ZERO, 23, Color(_accent, 0.14 if _hover_card else 0.09), true, -1, true)
	_card.draw_arc(Vector2.ZERO, 23, 0, TAU, 64, Color(_accent, 0.72 if _hover_card else 0.52), 1.2, true)
	match _status.text:
		Updates.FINISHED:
			_tick()
		Updates.NEEDS:
			_card.draw_line(Vector2(0, -11), Vector2(0, 4), _accent, 3.5, true)
			_card.draw_circle(Vector2(0, 10), 2.2, _accent, true, -1, true)
		Updates.APPROVAL:
			_card.draw_polyline(PackedVector2Array([Vector2(0, -14), Vector2(11, -9), Vector2(10, 5),
				Vector2(6, 10), Vector2(0, 14), Vector2(-6, 10), Vector2(-10, 5), Vector2(-11, -9), Vector2(0, -14)]), _accent, 2, true)
			_card.draw_set_transform(Vector2(38, 51) * _unit, 0, Vector2.ONE * _unit * 0.57)
			_tick()


func _draw_badge() -> void:
	_badge_box.border_color = Color(_badge_accent, 0.95) if _hover_badge else Color(_badge_accent, 0.58)
	_badge.draw_style_box(_badge_box, Rect2(Vector2.ZERO, _badge.size))
	var dot_center := Vector2(15 * _unit, _badge.size.y * 0.5)
	_badge.draw_circle(dot_center, 6.5 * _unit, Color(_badge_accent, 0.16), true, -1, true)
	_badge.draw_circle(dot_center, 3.5 * _unit, _badge_accent, true, -1, true)
	var cap := Rect2(_badge_key.position, _badge_key.size)
	_cap_box.bg_color = Color(_badge_accent, 0.22 if _hover_badge else 0.14)
	_cap_box.border_color = Color(_badge_accent, 0.65)
	_badge.draw_style_box(_cap_box, cap)


func _tick() -> void:
	_card.draw_polyline(PackedVector2Array([Vector2(-10, 0), Vector2(-3, 7), Vector2(11, -8)]), _accent, 3, true)
