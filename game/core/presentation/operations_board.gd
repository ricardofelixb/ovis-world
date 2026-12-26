extends Node3D

signal flipped
signal chosen(key: String)
signal hovered
signal paged

const Seating = preload("seating.gd")
const PAGE := 4
const PITCH := 0.213
const DIRECTORY_WIDTHS: Array[float] = [0.41, 1.19, 0.88, 0.40, 0.41, 0.71]
const AGENT_LABEL_LIMIT := 40
const SHIPPED_WINDOW_MS := 6 * 3600 * 1000
const GOLD := Color("ffcb75")
const PAPER := Color("fff0cc")
const MINT := Color("98e5ce")

class Team:
	enum Priority { INPUT, ACTIVE, REST, AWAY }
	var priority := Priority.REST
	var status: String
	var requests := 0
	var total := 0
	var working := 0
	var alert := ""

	static func _request(agent: Dictionary) -> String:
		if agent.get("pendingPrompt", false) or agent.get("attention") == "approval":
			return "APPROVAL"
		if agent.get("attention") == "blocked":
			return "BLOCKED"
		return "NEED YOU" if agent.get("needsYou", false) else ""

	func _init(lead: Dictionary, members: Array[String], agents: Dictionary) -> void:
		if lead.get("freshness", "live") != "live":
			status = "AWAY" if lead.get("freshness") == "away" else "STALE"
			priority = Priority.AWAY
			return
		status = _request(lead)
		if status:
			requests = 1
		# Waiting alone is not an input request. Preserve the lead's wording.
		if not status or (status == "NEED YOU" and lead.get("attention") == "waiting"):
			status = str(lead.get("attention", "unknown")).to_upper()
		# Seating has already flattened live, same-machine descendants.
		total = members.size()
		for key in members:
			var helper: Dictionary = agents[key]
			_add_helper(helper)
		if requests:
			priority = Priority.INPUT
		elif working or status == "WORKING":
			priority = Priority.ACTIVE

	func _add_helper(helper: Dictionary) -> void:
		var request := _request(helper)
		if request:
			requests += 1
			if alert in ["", "NEED YOU"] or request == "APPROVAL":
				alert = request
		elif helper.get("attention") == "working":
			working += 1

	func summary() -> String:
		if priority == Priority.AWAY:
			return ""
		if not total:
			return "SOLO"
		var counts := "HELPERS %d/%d" % [working, total]
		return counts + " · " + alert if alert else counts

var header := ""
var news := ""
var reduced := false
var accepts_input: Callable
var _keys: Array = []
var _teams: Dictionary[String, Team] = {}
var _agents: Dictionary
var _machines: Dictionary
var _locations: Dictionary
var _cursor := 0
var _selected_key := ""
var _focused := false
var _now := 0
var _stale := false
var _ticker_story := "↑ ↓ SELECT · ENTER GO"
var _heading: Label3D
var _pages: Label3D
var _ticker: Label3D
var _activity: Label3D
var _leaves: Array[Node3D] = []
var _slats: Array[Array] = []
var _bars: Array[MeshInstance3D] = []
var _selected_mat := StandardMaterial3D.new()
var _flips: Dictionary[int, Tween] = {}
var _stories := PackedStringArray()


func _ready() -> void:
	_text(self, -0.785, 0.443, 0.091, GOLD).text = "DIRECTORY"
	_heading = _text(self, -0.06, 0.443, 0.071, GOLD)
	_pages = _text(self, 0.68, 0.443, 0.078, PAPER)
	_activity = _text(self, -0.66, -0.551, 0.062, MINT)
	_ticker = _text(self, 0.44, -0.551, 0.062, GOLD)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("142327")
	mat.roughness = 0.57
	_selected_mat.albedo_color = Color("243b40")
	_selected_mat.roughness = 0.52
	var bar_mat := StandardMaterial3D.new()
	bar_mat.albedo_color = GOLD
	bar_mat.emission_enabled = true
	bar_mat.emission = GOLD
	bar_mat.emission_energy_multiplier = 0.45
	bar_mat.roughness = 0.35
	var bar_mesh := BoxMesh.new()
	bar_mesh.size = Vector3(0.032, 0.194, 0.018)
	bar_mesh.material = bar_mat
	# A dark liner masks the compass between split flaps, never when idle.
	var liner := MeshInstance3D.new()
	var back := BoxMesh.new()
	back.size = Vector3(2.22, 1.142, 0.01)
	var felt := StandardMaterial3D.new()
	felt.albedo_color = Color("080e10")
	back.material = felt
	liner.mesh = back
	liner.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	liner.position = Vector3(0, -0.064, -0.017)
	add_child(liner)
	var slat := BoxMesh.new()
	slat.size = Vector3(2.19, 0.096, 0.014)
	slat.material = mat
	for i in PAGE:
		var leaf := Node3D.new()
		leaf.position.y = 0.263 - i * PITCH
		add_child(leaf)
		_leaves.append(leaf)
		var halves: Array[MeshInstance3D] = []
		for side: int in [-1, 1]:
			var half := MeshInstance3D.new()
			half.mesh = slat
			half.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			half.position.y = side * 0.050
			leaf.add_child(half)
			halves.append(half)
		_slats.append(halves)
		_text(leaf, -0.85, 0.05, 0.073, GOLD)
		_text(leaf, -0.59, 0.05, 0.074, PAPER).horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		_text(leaf, -0.59, -0.05, 0.058, PAPER).horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		_text(leaf, 1.035, 0.05, 0.071, PAPER).horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_text(leaf, -0.85, -0.05, 0.058, PAPER)
		_text(leaf, 1.035, -0.05, 0.061, PAPER).horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var bar := MeshInstance3D.new()
		bar.mesh = bar_mesh
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bar.position = Vector3(-1.079, 0.0, 0.002)
		bar.visible = false
		leaf.add_child(bar)
		_bars.append(bar)
	visible = false


func _text(parent: Node3D, x: float, y: float, height: float, color: Color) -> Label3D:
	var label := Label3D.new()
	label.font_size = 64
	label.pixel_size = height / 64
	label.outline_size = 0
	label.modulate = color
	label.position = Vector3(x, y, 0.012)
	parent.add_child(label)
	return label


static func _age(ms: int) -> String:
	var minutes := roundi(ms / 60000.0)
	return "NOW" if minutes <= 0 else "%dM" % minutes if minutes < 60 else "%dH" % floori(minutes / 60.0)


# Reject controls, paths and identity fallbacks before elision on any surface.
static var _unsafe := RegEx.create_from_string(r"[\p{Cc}\p{Cf}\p{Zl}\p{Zp}/\\:=]")


static func display_name(value: Variant, agent: Dictionary) -> String:
	if not value is String or _unsafe.search(str(value)):
		return ""
	var text := str(value).strip_edges()
	for field: String in ["key", "workspaceId", "machineId", "paneId", "terminalId"]:
		if text == agent.get(field):
			return ""
	return text


func set_directory(locations: Dictionary) -> void:
	_locations = locations


static func agent_label(agent: Dictionary, stale := false) -> String:
	var pane := display_name(agent.get("paneName"), agent)
	if pane and not stale and agent.get("freshness", "live") == "live":
		return _short(pane, AGENT_LABEL_LIMIT)
	var label := display_name(agent.get("label"), agent)
	if label != pane and label.to_lower() not in ["", "terminal", "agent"]:
		return _short(label, AGENT_LABEL_LIMIT)
	var kind := display_name(agent.get("agentKind"), agent)
	if kind.length() <= AGENT_LABEL_LIMIT and kind.replace("-", "_").is_valid_ascii_identifier():
		return kind
	return "Agent"


static func _helper(agent: Dictionary) -> bool:
	return agent.get("helper", false) or agent.get("parentKey")


func _by_priority(a: String, b: String) -> bool:
	if _teams[a].priority != _teams[b].priority:
		return _teams[a].priority < _teams[b].priority
	var first: Vector2i = _locations.get(a, Vector2i.MAX)
	var second: Vector2i = _locations.get(b, Vector2i.MAX)
	return first < second if first != second else a < b


func update(agents: Dictionary, machines: Dictionary, seating: Seating, stale: bool, now: int) -> void:
	var prev_page := floori(_cursor / float(PAGE))
	_agents = agents
	_machines = machines
	_teams.clear()
	var count := 0
	var helpers := 0
	for key: String in agents:
		var lead: Dictionary = agents[key]
		# A broken chain can have a desk without having a directory lead.
		if key.is_empty() or _helper(lead):
			continue
		var team := Team.new(lead, seating.helpers(key), agents)
		_teams[key] = team
		count += team.requests
		helpers += team.working
	_keys = _teams.keys()
	_keys.sort_custom(_by_priority)
	if _keys.is_empty():
		_cursor = 0
		_selected_key = ""
	elif _focused and not _selected_key.is_empty() and _keys.has(_selected_key):
		_cursor = _keys.find(_selected_key)
	elif _focused:
		_cursor = clampi(_cursor, 0, _keys.size() - 1)
		_selected_key = _keys[_cursor]
	else:
		var pages := ceili(_keys.size() / float(PAGE))
		_cursor = mini(prev_page, pages - 1) * PAGE
		_selected_key = _keys[_cursor]
	_now = now
	_stale = stale
	var show_board := stale or not _keys.is_empty()
	if visible != show_board:
		visible = show_board
	header = "RECONNECTING" if stale else "NEED YOU %d" % count
	_fit(_heading, header, 0.63)
	var heading_ink := GOLD.darkened(0.3) if stale else GOLD
	if _heading.modulate != heading_ink:
		_heading.modulate = heading_ink
	_update_news(helpers, now)
	_render(true)


func _update_news(helpers: int, now: int) -> void:
	var recent: Array[Dictionary] = []
	for key: String in _keys:
		var agent: Dictionary = _agents[key]
		if _teams[key].priority != Team.Priority.AWAY and agent.get("attention") == "done" and agent.has("changedAt"):
			var age: int = now - agent.changedAt
			if age >= 0 and age < SHIPPED_WINDOW_MS:
				recent.append(agent)
	recent.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.changedAt > b.changedAt)
	_stories.clear()
	for agent: Dictionary in recent.slice(0, 3):
		var elapsed: int = now - agent.changedAt
		_stories.append("%s SHIPPED %s" % [agent_label(agent, _stale).to_upper(), _age(elapsed)])
	var completions := _stories.size()
	var activity := "%d HELPER%s AT WORK" % [helpers, "" if helpers == 1 else "S"]
	if helpers:
		_stories.append(activity)
	news = "" if _stale else "   /   ".join(_stories)
	_ticker_story = _stories[floori(now / 5000.0) % completions] if completions else "↑ ↓ SELECT · ENTER GO"
	_fit(_activity, "" if _stale else activity, 0.8)
	_refresh_ticker()


func _refresh_ticker() -> void:
	var story := _ticker_story
	if _stale:
		story = "LAST KNOWN STATUS"
	elif _focused:
		story = "↑ ↓ SELECT · ENTER GO" if _can_choose(selected_key()) else "AGENT AWAY"
	_fit(_ticker, story, 1.24)
	var ticker_ink := GOLD.darkened(0.2) if _stale else GOLD
	if _ticker.modulate != ticker_ink:
		_ticker.modulate = ticker_ink


func _render(animate: bool) -> void:
	var start := _cursor - _cursor % PAGE
	var page := "‹    %02d  /  %02d    ›" % [1 + floori(start / float(PAGE)), ceili(_keys.size() / float(PAGE))] if _keys else ""
	_fit(_pages, page, 0.7)
	for i in PAGE:
		var n := start + i
		var leaf := _leaves[i]
		leaf.visible = n < _keys.size()
		if not leaf.visible:
			leaf.remove_meta(&"key")
			continue
		var key: String = _keys[n]
		var changed := _write_row(leaf, key)
		if animate and changed and not _stale and leaf.get_meta(&"key", "") == key:
			flipped.emit()
			_flip(i, leaf)
		elif not animate and not _stale:
			_flip(i, leaf)
		# A restored row is an opening, not a change to a live flap.
		leaf.set_meta(&"key", "" if _stale else key)
	_update_highlight()


func _update_highlight() -> void:
	var start := _cursor - _cursor % PAGE
	for i in PAGE:
		var leaf := _leaves[i]
		var active := _focused and not _stale and leaf.visible and start + i == _cursor
		_bars[i].visible = active
		for half: MeshInstance3D in _slats[i]:
			half.material_override = _selected_mat if active else null
	if _focused:
		_refresh_ticker()


static func _elide(value: String, limit: int, fallback: String = "—") -> String:
	var text := value.strip_escapes().strip_edges().to_upper()
	if text.is_empty():
		return fallback
	return _short(text, limit)


static func _short(text: String, limit: int) -> String:
	return text if text.length() <= limit else text.left(limit - 5) + "…" + text.right(4)


func _write_row(leaf: Node3D, key: String) -> bool:
	var agent: Dictionary = _agents[key]
	var team := _teams[key]
	var pc: Dictionary = _machines.get(agent.get("machineId"), {})
	var machine := display_name(pc.get("name"), agent)
	var age: int = _now - agent.get("changedAt", _now)
	var clock := _age(age) if agent.has("changedAt") else "—"
	var place: Vector2i = _locations.get(key, Vector2i.ZERO)
	var address := "F%02d  D%02d" % [place.x, place.y] if place.x > 0 and place.y > 0 else "—"
	if place.y > Seating.DESKS:
		address = "F%02d  LAP" % place.x
	var project := display_name(agent.get("workspaceLabel"), agent)
	var source := "%s / %s" % [_elide(machine, 18, "MACHINE"), _elide(project, 24, "WORKSPACE")]
	var urgent := team.status in ["BLOCKED", "WAITING", "APPROVAL", "NEED YOU"]
	var status_ink := GOLD if urgent else MINT if team.status == "WORKING" else PAPER
	var helper_ink := GOLD if team.alert else MINT if team.working else PAPER
	var values: Array[String] = [address, agent_label(agent, _stale).to_upper(), source, team.status,
		clock, "" if _stale else team.summary()]
	var colors: Array[Color] = [GOLD, PAPER, PAPER, status_ink, PAPER, helper_ink]
	return _write_cells(leaf, values, colors, team.priority == Team.Priority.AWAY)


func _write_cells(leaf: Node3D, values: Array[String], colors: Array[Color], away: bool) -> bool:
	var changed := false
	for j in values.size():
		var label := leaf.get_child(j + 2) as Label3D
		if label.text != values[j]:
			_fit(label, values[j], DIRECTORY_WIDTHS[j])
			changed = changed or j != 4 # Ignore clock ticks.
		var ink := colors[j].darkened(0.2) if _stale or away else colors[j]
		if label.modulate != ink:
			label.modulate = ink
	return changed


func _fit(label: Label3D, text: String, cell: float) -> void:
	var prev_cell: float = label.get_meta(&"_cell", -1.0)
	if label.text == text and is_equal_approx(prev_cell, cell):
		return
	label.set_meta(&"_cell", cell)
	label.text = text
	var width := ThemeDB.fallback_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size).x
	label.scale.x = minf(1.0, cell / maxf(0.01, width * label.pixel_size))


func _flip(i: int, leaf: Node3D) -> void:
	if reduced:
		return
	if _flips.has(i):
		_flips[i].kill()
	_flips[i] = leaf.create_tween()
	_flips[i].tween_property(leaf, "rotation:x", 0.0, 0.17).from(-1.48)


func set_focused(active: bool) -> void:
	if _focused == active:
		return
	_focused = active
	if _focused and not _keys.is_empty():
		_cursor = mini(_cursor - _cursor % PAGE, _keys.size() - 1)
		_selected_key = _keys[_cursor]
	_refresh_ticker()
	_update_highlight()


func selected_key() -> String:
	if _stale or _cursor < 0 or _cursor >= _keys.size():
		return ""
	return _keys[_cursor]


func _can_choose(key: String) -> bool:
	if _stale or key.is_empty() or not _teams.has(key):
		return false
	if _teams[key].priority == Team.Priority.AWAY:
		return false
	var place: Vector2i = _locations.get(key, Vector2i.ZERO)
	return place.x > 0 and place.y > 0


func move(offset: int) -> void:
	if _stale or _keys.is_empty() or offset == 0:
		return
	var old_page := floori(_cursor / float(PAGE))
	var next := posmod(_cursor + offset, _keys.size())
	if next == _cursor:
		return
	_cursor = next
	_selected_key = _keys[_cursor]
	if floori(_cursor / float(PAGE)) != old_page:
		_render(false)
		paged.emit()
	else:
		_update_highlight()
		hovered.emit()


func turn_page(direction: int) -> void:
	if _stale or _keys.size() <= PAGE or direction == 0:
		return
	var pages := ceili(_keys.size() / float(PAGE))
	var next_page := posmod(floori(_cursor / float(PAGE)) + signi(direction), pages)
	_cursor = next_page * PAGE
	_selected_key = _keys[_cursor]
	_render(false)
	paged.emit()


func activate() -> void:
	var key := selected_key()
	if _can_choose(key):
		chosen.emit(key)


func _hit_surface(point: Vector2) -> Dictionary:
	var camera := get_viewport().get_camera_3d()
	if not camera:
		return {}
	var origin := to_local(camera.project_ray_origin(point))
	var ray := global_basis.inverse() * camera.project_ray_normal(point)
	if absf(ray.z) < 0.001 or origin.z <= 0 or ray.z >= 0:
		return {}
	var hit := origin - ray * origin.z / ray.z
	if absf(hit.x) > 1.1 or absf(hit.y) > 0.61:
		return {}
	if hit.y > 0.37 and hit.x > 0.3:
		return {"kind": "next" if hit.x > 0.68 else "prev"}
	var row := roundi((_leaves[0].position.y - hit.y) / PITCH)
	if row < 0 or row >= PAGE or not _leaves[row].visible \
		or absf(hit.y - _leaves[row].position.y) > PITCH * 0.5:
		return {}
	return {"kind": "row", "row": row}


func _unhandled_input(event: InputEvent) -> void:
	if not visible or _stale or (accepts_input.is_valid() and not accepts_input.call(event)):
		return
	var key := event as InputEventKey
	var click := event as InputEventMouseButton
	var motion := event as InputEventMouseMotion
	if key and key.pressed:
		match key.keycode:
			KEY_DOWN: move(1)
			KEY_UP: move(-1)
			KEY_RIGHT, KEY_PAGEDOWN: turn_page(1)
			KEY_LEFT, KEY_PAGEUP: turn_page(-1)
			KEY_ENTER, KEY_KP_ENTER:
				if not key.echo:
					activate()
			_: return
	elif motion:
		var hit := _hit_surface(motion.position)
		if hit.get("kind") != "row":
			return
		var row: int = hit.row
		var start := _cursor - _cursor % PAGE
		var index := start + row
		if index < _keys.size() and index != _cursor:
			_cursor = index
			_selected_key = _keys[_cursor]
			_update_highlight()
			hovered.emit()
		return
	elif click and click.pressed and click.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		turn_page(1 if click.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1)
	elif click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		var hit := _hit_surface(click.position)
		match hit.get("kind", ""):
			"prev": turn_page(-1)
			"next": turn_page(1)
			"row":
				var row: int = hit.row
				var start := _cursor - _cursor % PAGE
				var index := start + row
				if index >= _keys.size():
					return
				_cursor = index
				_selected_key = _keys[_cursor]
				_update_highlight()
				activate()
			_: return
	else:
		return
	get_viewport().set_input_as_handled()
