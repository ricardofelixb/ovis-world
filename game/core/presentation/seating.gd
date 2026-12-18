extends RefCounted

const DESKS := 12

var floor_count := 1
var _slots: Dictionary[String, int] = {}
var _occupants: Dictionary[int, String] = {}


func reconcile(agents: Dictionary) -> void:
	_slots.clear()
	_occupants.clear()
	floor_count = 1
	var keys := agents.keys()
	keys.sort()
	for key: String in keys:
		_seat(key, _slots.size())


func _seat(key: String, slot: int) -> void:
	_slots[key] = slot
	_occupants[slot] = key
	floor_count = maxi(floor_count, location(key).x)


func occupant(floor_number: int, desk_number: int) -> String:
	if floor_number < 1 or floor_number > floor_count or desk_number < 1 or desk_number > DESKS:
		return ""
	return _occupants.get((floor_number - 1) * DESKS + desk_number - 1, "")


func location(key: String) -> Vector2i:
	if not _slots.has(key):
		return Vector2i.ZERO
	var slot := _slots[key]
	return Vector2i(1 + floori(slot / float(DESKS)), 1 + slot % DESKS)
