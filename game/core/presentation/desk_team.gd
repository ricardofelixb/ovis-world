extends Node3D

## Mount directly under HeroDesk, in the Folio's local coordinates.
const LIMIT := 3
var _owner := ""
var _waiting: Array[Dictionary] = []
var _pin := {}
var _start := 0
var _targets: Dictionary[String, Node3D] = {}
var _badge := Label3D.new()


func _init() -> void:
	_badge.position = Vector3(-.296, .821, .36)
	_badge.font_size = 96
	_badge.pixel_size = .00044
	_badge.outline_size = 0
	_badge.modulate = Color("ffdda1")
	_badge.hide()
	add_child(_badge)


func apply(floor_number: int, desk_number: int, lead: Dictionary, members: Array[Dictionary],
		selected: String, stale: bool, reduced: bool) -> void:
	var owner := str(lead.get("key", ""))
	var previous := str(_pin.get("key", ""))
	_waiting.clear()
	_pin = {}
	if not lead.is_empty():
		for member in members:
			if member.key == selected:
				_pin = member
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
		shown.push_front(_pin)
	var current: Dictionary[String, Node3D] = {}
	for member: Dictionary in shown:
		var key := str(member.key)
		var target: Node3D = _targets.get(key)
		if not target:
			target = Node3D.new()
			add_child(target)
		target.position = Vector3(-.93 + current.size() * .218, .86, .252)
		current[key] = target
	for key in _targets:
		if key != "+N" and not current.has(key):
			_targets[key].free()
	_badge.visible = hidden > 0
	if _badge.visible:
		_badge.text = "+%d" % hidden
		current["+N"] = _badge
	_targets = current
