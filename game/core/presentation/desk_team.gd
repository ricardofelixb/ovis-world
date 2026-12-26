extends Node3D

## Mount directly under HeroDesk. Apply after DeskCues so the Folio's existing
## nameplate shows the desk address as well as the lead's status.
const Miniature = preload("desk_miniature.gd")
const SessionState = preload("res://core/session.gd")
const LIMIT := 3
var _stale := false
var _reduced := false
var _selected := ""
var _owner := ""
var _waiting: Array[Dictionary] = []
var _pin := {}
var _pin_slot := 0
var _start := 0
var _targets: Dictionary[String, Node3D] = {}
var _badge := Label3D.new()
var _name: Label3D
var _detail: Label3D
var _lenses: Array[StandardMaterial3D] = []
var _frame := MeshInstance3D.new()
var _session: SessionState
var _draw_distance := Miniature.DRAW_DISTANCE


func _init() -> void:
	_badge.position = Vector3(-.296, .821, .36)
	_badge.font_size = 96
	_badge.visibility_range_end = Miniature.DRAW_DISTANCE
	_badge.outline_size = 0
	_badge.modulate = Color("ffdda1")
	_frame.mesh = Miniature.Sculpt.new().accessories().Badge
	_frame.visibility_range_end = Miniature.DRAW_DISTANCE
	_frame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_badge.add_child(_frame)
	_badge.hide()
	add_child(_badge)


func _enter_tree() -> void:
	_session = get_node_or_null("/root/Session") as SessionState
	if _session:
		_session.graphics.applied.connect(_apply_graphics)
		_apply_graphics(_session.graphics.preset)


func _exit_tree() -> void:
	if _session and _session.graphics.applied.is_connected(_apply_graphics):
		_session.graphics.applied.disconnect(_apply_graphics)
	_session = null


# Ultra shows helpers across the floor. Pointer reach keeps DRAW_DISTANCE.
func _apply_graphics(preset: String) -> void:
	_draw_distance = Miniature.ULTRA_DRAW_DISTANCE if preset == "ultra" else Miniature.DRAW_DISTANCE
	_badge.visibility_range_end = _draw_distance
	_frame.visibility_range_end = _draw_distance
	for target: Node3D in _targets.values():
		if target is Miniature:
			(target as Miniature).set_draw_distance(_draw_distance)


func apply(floor_number: int, desk_number: int, lead: Dictionary, members: Array[Dictionary],
		selected: String, stale: bool, reduced: bool) -> void:
	_stale = stale or lead.get("freshness", "live") != "live"
	_reduced = reduced
	_selected = selected
	_placard(floor_number, desk_number, lead, stale)
	var owner := str(lead.get("key", ""))
	var previous := str(_pin.get("key", ""))
	_pin = {}
	_waiting.clear()
	if not lead.is_empty():
		_waiting.assign(members)
	# Page the others in pairs, rather than replacing a third member who
	# would then be unreachable on every trip through the roster.
	if _waiting.size() > LIMIT and not selected.is_empty():
		for i in _waiting.size():
			if _waiting[i].key == selected:
				_pin_slot = i % LIMIT
				_pin = _waiting.pop_at(i)
				break
	if owner != _owner or previous != _pin.get("key", "") or _start >= _waiting.size():
		_start = 0
	_owner = owner
	_show_page()


func cycle() -> void:
	if not _badge.visible:
		return
	_start += _page_size()
	if _start >= _waiting.size():
		_start = 0
	_show_page()


func targets() -> Dictionary[String, Node3D]:
	return _targets


func _bind_plate() -> bool:
	var desk := get_parent()
	if not desk or not desk.has_node("nameplate"):
		return false
	_name = desk.get_node("nameplate/Inscription") as Label3D
	_detail = desk.get_node("nameplate/Status") as Label3D
	# The packer gives each LOD a scene-local Signal lens.
	for plate: MeshInstance3D in desk.find_children("SM_Plate*", "MeshInstance3D", true, false):
		for i in plate.mesh.get_surface_count():
			if plate.mesh.surface_get_material(i).resource_name == "Signal":
				_lenses.append(plate.get_active_material(i) as StandardMaterial3D)
	return true


func _placard(floor_number: int, desk_number: int, lead: Dictionary, stale: bool) -> void:
	if not _name and not _bind_plate():
		return
	var vacant := lead.is_empty()
	var dim := vacant or _stale
	var status := str(lead.get("attention", "idle")).to_upper()
	var asking: bool = not dim and (lead.get("needsYou", false) or status == "BLOCKED")
	var word := "NEED YOU" if asking else status
	if _stale:
		word = "RECONNECTING" if stale else "AWAY"
	var label := preload("operations_board.gd").agent_label(lead, stale)
	var address := "F%d   /   %02d" % [floor_number, desk_number]
	if desk_number > preload("seating.gd").DESKS:
		address = "ON BREAK"
	_inscribe(_name, "Vacant" if vacant else label, .00036, dim)
	_inscribe(_detail, address if vacant else address + "    ·    " + word, .00027, dim)
	var tint := Color("ff973e") if asking else Color("64dbc2") if status == "WORKING" else Color("ffe1a5")
	var next_albedo := Color("344549") if dim else tint
	var next_energy := 0.0 if dim else 1.8 if asking else .48
	for lens in _lenses:
		if lens.albedo_color != next_albedo:
			lens.albedo_color = next_albedo
		if lens.emission != tint:
			lens.emission = tint
		if not is_equal_approx(lens.emission_energy_multiplier, next_energy):
			lens.emission_energy_multiplier = next_energy


static func _inscribe(line: Label3D, text: String, size: float, dim: bool) -> void:
	var alpha := .5 if dim else 1.0
	if not is_equal_approx(line.modulate.a, alpha):
		line.modulate.a = alpha
	fit_inscription(line, text, size, .195)


# Keep the frame and child labels at their original physical size.
static func fit_inscription(line: Label3D, text: String, size: float, span: float) -> void:
	var key := Vector2(size, span)
	if line.text == text and line.get_meta(&"_fit", Vector2.ZERO) == key:
		return
	line.set_meta(&"_fit", key)
	line.text = text
	var width := ThemeDB.fallback_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, line.font_size).x
	line.pixel_size = minf(size, span / maxf(1, width))


func _page_size() -> int:
	return LIMIT if _pin.is_empty() else LIMIT - 1


func _show_page() -> void:
	var shown := _waiting.slice(_start, _start + _page_size())
	var hidden := _waiting.size() - shown.size()
	if not _pin.is_empty():
		shown.insert(mini(_pin_slot, shown.size()), _pin)
	var current: Dictionary[String, Node3D] = {}
	for member: Dictionary in shown:
		current[member.key] = _seat(member, current.size())
	for key in _targets:
		if key != "+N" and not current.has(key):
			_targets[key].free()
	_badge.visible = hidden > 0
	if _badge.visible:
		_badge.text = "+%d" % hidden
		_badge.pixel_size = minf(.00044, .0014 / _badge.text.length())
		current["+N"] = _badge
	_targets = current


func _seat(member: Dictionary, slot: int) -> Miniature:
	var key := str(member.key)
	var species := StringName(str(member.get("species", "sheep")))
	if not Miniature.Cast.EYE_DEPTH.has(species):
		species = &"sheep"
	var target: Miniature = _targets.get(key)
	if target and target.species != species:
		target.free()
	if not is_instance_valid(target):
		target = Miniature.new(species, key)
		target.set_draw_distance(_draw_distance)
		add_child(target)
	# The notebook ends at z=.167, the flag pivot at .191. Leave the
	# guest's centreline clear, even when the lead lowers the pennant.
	target.position = Vector3(-.93 + slot * .218, .74 + Miniature.CENTER_HEIGHT, .286)
	target.pose(member, key == _selected, _stale, _reduced)
	return target
