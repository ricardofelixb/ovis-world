extends Node3D

signal called(key: String)
signal flipped

const PAGE := 4
const PITCH := 0.213
const COLUMN_WIDTHS: Array[float] = [0.17, 0.61, 0.49, 0.42, 0.24]
const DIRECTORY_WIDTHS: Array[float] = [0.41, 1.14, 1.14, 0.45, 0.45, 0.41]
const SHIPPED_WINDOW_MS := 6 * 3600 * 1000
const GOLD := Color("ffcb75")
const PAPER := Color("fff0cc")
const MINT := Color("98e5ce")

var header := ""
var news := ""
var reduced := false
var accepts_input: Callable
var _keys: Array = []
var _agents: Dictionary
var _machines: Dictionary
var _directory := false
var _locations: Dictionary
var _cursor := 0
var _now := 0
var _stale := false
var _heading: Label3D
var _pages: Label3D
var _ticker: Label3D
var _activity: Label3D
var _leaves: Array[Node3D] = []
var _flips: Dictionary[int, Tween] = {}
var _stories := PackedStringArray()


func _ready() -> void:
	_heading = _text(self, -0.57, 0.443, 0.102, GOLD)
	_pages = _text(self, 0.68, 0.443, 0.065, PAPER)
	_ticker = _text(self, 0, -0.551, 0.071, GOLD)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("142327")
	mat.roughness = 0.57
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
		for side: int in [-1, 1]:
			var half := MeshInstance3D.new()
			half.mesh = slat
			half.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			half.position.y = side * 0.050
			leaf.add_child(half)
		_text(leaf, -0.97, 0, 0.058, GOLD)
		_text(leaf, -0.56, 0, 0.074, PAPER)
		_text(leaf, 0.055, 0, 0.058, PAPER)
		_text(leaf, 0.58, 0, 0.062, MINT)
		_text(leaf, 0.94, 0, 0.054, PAPER)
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


static func _short(value: String, length: int) -> String:
	return value.strip_escapes().strip_edges().to_upper().left(length)


# Opt in even when there are no assigned seats. A directory never calls a row.
func set_directory(locations: Dictionary) -> void:
	_directory = true
	_locations = locations


# Use each half of the existing split flap as a separate line. Keep the
# same physical pitch, page controls, hinges and mouse targets in both modes.
func _layout_directory() -> void:
	_text(self, -0.785, 0.443, 0.091, GOLD).text = "DIRECTORY"
	_heading.position.x = -0.06
	_heading.pixel_size = 0.071 / 64
	_pages.pixel_size = 0.078 / 64
	_activity = _text(self, -0.66, -0.551, 0.062, MINT)
	_ticker.position.x = 0.44
	_ticker.pixel_size = 0.062 / 64
	for leaf in _leaves:
		var address := leaf.get_child(2) as Label3D
		var agent := leaf.get_child(3) as Label3D
		var source := leaf.get_child(4) as Label3D
		var state := leaf.get_child(5) as Label3D
		var age := leaf.get_child(6) as Label3D
		address.position = Vector3(-0.85, 0.05, 0.012)
		address.pixel_size = 0.073 / 64
		agent.position = Vector3(-0.59, 0.05, 0.012)
		source.position = Vector3(-0.59, -0.05, 0.012)
		agent.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		source.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		state.position = Vector3(0.83, 0.05, 0.012)
		state.pixel_size = 0.071 / 64
		age.position = Vector3(0.83, -0.05, 0.012)
		_text(leaf, -0.85, -0.05, 0.056, PAPER)
		# Even unchanged text needs fitting to the new column widths.
		for cell: Label3D in [address, agent, source, state, age]:
			cell.text = ""
		leaf.remove_meta(&"key")


static func _helper(agent: Dictionary) -> bool:
	return agent.get("helper", false) or agent.get("parentKey")


func _by_desk(a: String, b: String) -> bool:
	var first: Vector2i = _locations.get(a, Vector2i.MAX)
	var second: Vector2i = _locations.get(b, Vector2i.MAX)
	if first != second:
		return first < second
	var left: Dictionary = _agents[a]
	var right: Dictionary = _agents[b]
	var helper := _helper(left)
	return a < b if helper == _helper(right) else not helper


func update(agents: Dictionary, machines: Dictionary, count: int, helpers: int, stale: bool, now: int) -> void:
	var previous := str(_keys[_cursor]) if _keys else ""
	_agents = agents
	_machines = machines
	_keys = agents.keys()
	if _directory:
		if not _activity:
			_layout_directory()
		_keys.sort_custom(_by_desk)
		_cursor = mini(_cursor, maxi(0, _keys.size() - 1))
		_cursor -= _cursor % PAGE
	else:
		_cursor = maxi(0, _keys.find(previous))
	_now = now
	_stale = stale
	visible = stale or not _keys.is_empty()
	header = "RECONNECTING" if stale else "NEED YOU %d" % count
	if _directory:
		_fit(_heading, header, 0.63)
	else:
		_heading.text = header
	_heading.modulate = GOLD.darkened(0.3) if stale else GOLD
	_update_news(helpers, now)
	_render(true)


func _update_news(helpers: int, now: int) -> void:
	var recent: Array[Dictionary] = []
	for agent: Dictionary in _agents.values():
		if agent.get("freshness", "live") != "live" or (_directory and _helper(agent)):
			continue
		if agent.get("attention") == "done" and not agent.get("parentKey") and agent.has("changedAt"):
			var age: int = now - agent.changedAt
			if age >= 0 and age < SHIPPED_WINDOW_MS:
				recent.append(agent)
	recent.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.changedAt > b.changedAt)
	_stories.clear()
	for agent: Dictionary in recent.slice(0, 3):
		var elapsed: int = now - agent.changedAt
		_stories.append("%s SHIPPED %s" % [_short(str(agent.get("label", "")), 14), _age(elapsed)])
	var completions := _stories.size()
	var activity := "%d HELPER%s AT WORK" % [helpers, "" if helpers == 1 else "S"]
	if helpers:
		_stories.append(activity)
	news = "   /   ".join(_stories)
	var count := completions if _directory else _stories.size()
	var story := "↑ ↓   BROWSE PAGES" if _directory else "↑ ↓   SELECT     /     ENTER   CALL"
	if count:
		story = _stories[floori(now / 5000.0) % count]
	if _stale:
		story = "LAST KNOWN STATUS"
	if _directory:
		_fit(_activity, "" if _stale else activity, 0.8)
		_fit(_ticker, story, 1.24)
	else:
		_ticker.text = story
	_ticker.modulate = GOLD.darkened(0.2 if _directory else 0.5) if _stale else GOLD


func _render(animate: bool) -> void:
	var start := _cursor - _cursor % PAGE
	var page := "‹    %02d  /  %02d    ›" % [1 + floori(start / float(PAGE)), ceili(_keys.size() / float(PAGE))] if _keys else ""
	if _directory:
		_fit(_pages, page, 0.7)
	else:
		_pages.text = page
	for i in PAGE:
		var n := start + i
		var leaf := _leaves[i]
		leaf.visible = n < _keys.size()
		if not leaf.visible:
			leaf.remove_meta(&"key")
			continue
		var key: String = _keys[n]
		var agent: Dictionary = _agents[key]
		var changed := _write_row(leaf, agent, n)
		if animate and changed and not _stale and leaf.get_meta(&"key", "") == key:
			flipped.emit()
			_flip(i, leaf)
		elif _directory and not animate and not _stale:
			_flip(i, leaf)
		leaf.set_meta(&"key", key)


func _write_row(leaf: Node3D, agent: Dictionary, n: int) -> bool:
	var pc := str(agent.get("machineId", ""))
	var machine: Dictionary = _machines.get(pc, {})
	var state := str(agent.get("attention", "unknown")).to_upper()
	var age: int = _now - agent.get("changedAt", _now)
	var clock := _age(age) if agent.has("changedAt") else "—"
	if _directory:
		return _write_directory(leaf, str(_keys[n]), agent, str(machine.get("name", pc)), state, clock)
	if agent.get("freshness", "live") != "live":
		state = "AWAY"
	elif agent.get("needsYou", false):
		state = "NEED YOU"
	var values: Array[String] = ["▶" if n == _cursor else "%02d" % (n + 1),
		_short(str(agent.get("label", "")), 10), _short(str(machine.get("name", pc)), 9), state, clock]
	var name_ink := GOLD if n == _cursor else PAPER
	var colors: Array[Color] = [name_ink, name_ink, PAPER, GOLD if state == "NEED YOU" else MINT, PAPER]
	return _write_cells(leaf, values, colors, state == "AWAY")


static func _elide(value: String, limit: int, fallback: String = "—") -> String:
	var text := value.strip_escapes().strip_edges().to_upper()
	if text.is_empty():
		return fallback
	return text if text.length() <= limit else text.left(limit - 5) + "…" + text.right(4)


func _write_directory(leaf: Node3D, key: String, agent: Dictionary, machine: String, state: String, clock: String) -> bool:
	var place: Vector2i = _locations.get(key, Vector2i.ZERO)
	var address := "F%02d  D%02d" % [place.x, place.y] if place.x > 0 and place.y > 0 else "—"
	var project := str(agent.workspaceLabel) if agent.get("workspaceLabel") else ""
	var source := "%s / %s" % [_elide(machine, 12), _elide(project, 14, "WORKSPACE")]
	var freshness := str(agent.get("freshness", "live"))
	if freshness != "live":
		state = freshness.to_upper()
	elif agent.get("pendingPrompt", false):
		state = "APPROVAL"
	elif agent.get("needsYou", false) and state not in ["BLOCKED", "WAITING", "APPROVAL"]:
		state = "NEED YOU"
	var urgent := state in ["BLOCKED", "WAITING", "APPROVAL", "NEED YOU"]
	var helper := _helper(agent)
	var values: Array[String] = [address, _elide(str(agent.get("label", "")), 22), source, state,
		clock, "HELPER" if helper else "LEAD"]
	var colors: Array[Color] = [GOLD, PAPER, PAPER, GOLD if urgent else MINT, PAPER, MINT if helper else PAPER]
	return _write_cells(leaf, values, colors, freshness != "live")


func _write_cells(leaf: Node3D, values: Array[String], colors: Array[Color], away: bool) -> bool:
	var widths := DIRECTORY_WIDTHS if _directory else COLUMN_WIDTHS
	var dim := 0.2 if _directory else 0.52
	var changed := false
	for j in values.size():
		var label := leaf.get_child(j + 2) as Label3D
		if label.text != values[j]:
			_fit(label, values[j], widths[j])
			# Neither clock ticks nor the legacy selection move a flap.
			changed = changed or (j != 4 and (_directory or j != 0))
		var ink := colors[j].darkened(dim) if _stale or away else colors[j]
		if label.modulate != ink:
			label.modulate = ink
	return changed


func _fit(label: Label3D, text: String, cell: float) -> void:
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


func move(offset: int) -> void:
	if _directory:
		if _keys.size() <= PAGE or offset == 0:
			return
		# Desktop arrows send ±1 and the board's page buttons send ±PAGE.
		var pages := ceili(_keys.size() / float(PAGE))
		_cursor = posmod(_cursor + signi(offset) * PAGE, pages * PAGE)
	else:
		_cursor = clampi(_cursor + offset, 0, maxi(0, _keys.size() - 1))
	_render(false)


func activate() -> void:
	if _directory:
		move(PAGE)
	elif _keys and not _stale:
		called.emit(str(_keys[_cursor]))


func _unhandled_input(event: InputEvent) -> void:
	if not visible or _stale or (accepts_input.is_valid() and not accepts_input.call(event)):
		return
	var key := event as InputEventKey
	var click := event as InputEventMouseButton
	if key and key.pressed:
		match key.keycode:
			KEY_DOWN: move(1)
			KEY_UP: move(-1)
			KEY_PAGEDOWN: move(PAGE)
			KEY_PAGEUP: move(-PAGE)
			KEY_ENTER, KEY_KP_ENTER: activate()
			_: return
	elif click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		var camera := get_viewport().get_camera_3d()
		if not camera:
			return
		var origin := to_local(camera.project_ray_origin(click.position))
		var ray := global_basis.inverse() * camera.project_ray_normal(click.position)
		if absf(ray.z) < 0.001 or origin.z <= 0 or ray.z >= 0:
			return
		var hit := origin - ray * origin.z / ray.z
		if absf(hit.x) > 1.1 or absf(hit.y) > 0.61:
			return
		if hit.y > 0.37 and hit.x > 0.3:
			move(PAGE if hit.x > 0.68 else -PAGE)
		else:
			var row := roundi((_leaves[0].position.y - hit.y) / PITCH)
			if row < 0 or row >= PAGE or not _leaves[row].visible:
				return
			if not _directory:
				move(row - _cursor % PAGE)
			activate()
	else:
		return
	get_viewport().set_input_as_handled()
