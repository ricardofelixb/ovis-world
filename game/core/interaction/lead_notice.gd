extends CanvasLayer

const SessionState = preload("res://core/session.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const Updates = preload("lead_updates.gd")
const PRIORITY := [Updates.FINISHED, Updates.NEEDS, Updates.APPROVAL]
const ACCENTS := [Color("89e6c4"), Color("ffda92"), Color("ffb480")]
const LIMIT := 4
const HOLD := 4.5
var _session: SessionState
var _queue: Array[Dictionary] = []
var _age := 0.0
var _unit := 1.0
var _accent: Color
var _card := Control.new()
var _glass := StyleBoxFlat.new()
var _status := Label.new()
var _hero := Label.new()
var _context := Label.new()


func setup(session: SessionState, updates: Updates) -> void:
	_session = session
	layer = 2
	_clear()
	_card.name = "Card"
	_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card.auto_translate_mode = AUTO_TRANSLATE_MODE_DISABLED
	add_child(_card)
	_glass.bg_color = Color("101922f5")
	_glass.border_color = Color("ffe2ab88")
	_glass.set_border_width_all(1)
	_glass.shadow_color = Color("03090f77")
	_card.draw.connect(_draw_glass)
	_label(_status, "Status", Color.WHITE, 0.58)
	_label(_hero, "Conductor", Color("fff5e0"), 0.64)
	_label(_context, "Context", Color("c6d3d9"), 0.14)
	updates.updated.connect(_updated)
	updates.cleared.connect(_clear)
	get_viewport().size_changed.connect(_layout)
	session.comfort.changed.connect(_layout)


func _label(label: Label, id: String, ink: Color, weight: float) -> void:
	label.name = id
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.clip_text = true
	label.max_lines_visible = 1
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS_FORCE
	var font := FontVariation.new()
	font.variation_embolden = weight
	label.add_theme_font_override("font", font)
	label.add_theme_color_override("font_color", ink)
	_card.add_child(label)


func _clear() -> void:
	_queue.clear()
	hide()
	set_process(false)


func _relevant(item: Dictionary) -> bool:
	var agent: Dictionary = _session.mirror.agents.get(item.key, {})
	if not Updates.lead(agent):
		return false
	match item.kind:
		Updates.APPROVAL: return agent.get("pendingPrompt", false)
		Updates.NEEDS: return agent.get("needsYou", false)
		_: return agent.get("attention") == "done" and not agent.get("finishSeen", false)


func _updated(_previous: Dictionary, alerts: Dictionary) -> void:
	var current: String = "" if _queue.is_empty() else _queue[0].key
	for i in range(_queue.size() - 1, -1, -1):
		if alerts.has(_queue[i].key) or not _relevant(_queue[i]):
			_queue.remove_at(i)
	# Stable within each priority; an urgent request can interrupt a finish.
	for key: String in alerts:
		var priority := PRIORITY.find(alerts[key])
		var index := 0
		while index < _queue.size() and priority <= _queue[index].priority:
			index += 1
		_queue.insert(index, {"key":key, "kind":alerts[key], "priority":priority})
		if _queue.size() > LIMIT:
			_queue.pop_back()
	if _queue.is_empty():
		_clear()
	elif _queue[0].key != current or alerts.has(current):
		_present()


func _present() -> void:
	var item := _queue[0]
	var row: Dictionary = _session.mirror.agents[item.key]
	var machine: Dictionary = _session.mirror.machines.get(row.get("machineId"), {})
	var workspace := Board.display_name(row.get("workspaceLabel"), row)
	var pc := Board.display_name(machine.get("name"), row)
	_hero.text = Board.agent_label(row)
	_status.text = item.kind
	_accent = ACCENTS[item.priority]
	_status.add_theme_color_override("font_color", _accent)
	_context.text = "%s  ·  %s" % [Board._short(workspace, 17) if workspace else "Workspace",
		Board._short(pc, 14) if pc else "Machine"]
	_age = 0
	show()
	_layout()
	set_process(true)


func _process(delta: float) -> void:
	advance(delta)


func advance(delta: float) -> void:
	_age += delta
	if _age >= HOLD:
		_queue.pop_front()
		if _queue.is_empty():
			_clear()
		else:
			_present()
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
	_card.size = Vector2(minf(368 * _unit, view.x - 2 * inset), 102 * _unit).round()
	_card.position = Vector2(view.x - inset - _card.size.x, inset)
	_glass.set_corner_radius_all(roundi(13 * _unit))
	_glass.shadow_size = roundi(10 * _unit)
	_place(_status, 14, 10, 22)
	_place(_hero, 23, 32, 33)
	_place(_context, 14, 67, 22)
	_card.queue_redraw()
	_fade()


func _place(label: Label, points: int, top: int, height: int) -> void:
	label.add_theme_font_size_override("font_size", roundi(points * _unit))
	label.position = (Vector2(76, top) * _unit).round()
	label.size = Vector2(maxf(1, _card.size.x - 91 * _unit), height * _unit).round()


func _draw_glass() -> void:
	_card.draw_style_box(_glass, Rect2(Vector2.ZERO, _card.size))
	_card.draw_set_transform(Vector2(38, 51) * _unit, 0, Vector2.ONE * _unit)
	_card.draw_circle(Vector2.ZERO, 23, Color(_accent, 0.09), true, -1, true)
	_card.draw_arc(Vector2.ZERO, 23, 0, TAU, 64, Color(_accent, 0.52), 1.2, true)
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


func _tick() -> void:
	_card.draw_polyline(PackedVector2Array([Vector2(-10, 0), Vector2(-3, 7), Vector2(11, -8)]), _accent, 3, true)
