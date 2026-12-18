extends Node3D

## Mount directly under HeroDesk, in the Folio's local coordinates.
const Miniature = preload("desk_miniature.gd")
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


func _init() -> void:
	_badge.position = Vector3(-.296, .821, .36)
	_badge.font_size = 96
	_badge.pixel_size = .00044
	_badge.outline_size = 0
	_badge.modulate = Color("ffdda1")
	var frame := MeshInstance3D.new()
	frame.mesh = Miniature.Sculpt.new().accessories().Badge
	frame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_badge.add_child(frame)
	_badge.hide()
	add_child(_badge)


func apply(floor_number: int, desk_number: int, lead: Dictionary, members: Array[Dictionary],
		selected: String, stale: bool, reduced: bool) -> void:
	_stale = stale or lead.get("freshness", "live") != "live"
	_reduced = reduced
	_selected = selected
	var owner := str(lead.get("key", ""))
	var previous := str(_pin.get("key", ""))
	_waiting.clear()
	_pin = {}
	if not lead.is_empty():
		for member in members:
			if members.size() > LIMIT and member.key == selected:
				_pin = member
				if previous != selected:
					_pin_slot = _waiting.size() % LIMIT
			else:
				_waiting.append(member)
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


func _page_size() -> int:
	return LIMIT if _pin.is_empty() else LIMIT - 1


func _show_page() -> void:
	var shown := _waiting.slice(_start, _start + _page_size())
	var hidden := _waiting.size() - shown.size()
	if not _pin.is_empty():
		shown.insert(mini(_pin_slot, shown.size()), _pin)
	var current: Dictionary[String, Node3D] = {}
	for member: Dictionary in shown:
		var key := str(member.key)
		var species := StringName(str(member.get("species", "sheep")))
		if not Miniature.Cast.EYE_DEPTH.has(species):
			species = &"sheep"
		var target: Miniature = _targets.get(key)
		if target and target.species != species:
			target.free()
		if not is_instance_valid(target):
			target = Miniature.new(species, key)
			add_child(target)
		# The notebook ends at z=.167, the flag pivot at .191. Leave the
		# guest's centreline clear, even when the lead lowers the pennant.
		target.position = Vector3(-.93 + current.size() * .218, .74 + .462 * Miniature.SIZE, .286)
		target.pose(member, key == _selected, _stale, _reduced)
		current[key] = target
	for key in _targets:
		if key != "+N" and not current.has(key):
			_targets[key].free()
	_badge.visible = hidden > 0
	if _badge.visible:
		_badge.text = "+%d" % hidden
		_badge.pixel_size = minf(.00044, .0014 / _badge.text.length())
		current["+N"] = _badge
	_targets = current
