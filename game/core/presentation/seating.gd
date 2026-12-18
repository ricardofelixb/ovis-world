extends RefCounted

const DESKS := 12
const SPARE_FLOORS := 2

var floor_count := 1
var _slots: Dictionary[String, int] = {}
var _occupants: Dictionary[int, String] = {}
var _leads: Dictionary[String, String] = {}
var _helpers: Dictionary[String, Array] = {}


func reconcile(agents: Dictionary) -> void:
	_leads.clear()
	_helpers.clear()
	var leads: Array[String] = []
	var keys := agents.keys()
	keys.sort()
	for key: String in keys:
		var lead := _resolve(key, agents)
		if key == lead:
			leads.append(key)
		else:
			var group: Array = _helpers.get_or_add(lead, [])
			group.append(key)
	_allocate(leads)


func _allocate(leads: Array[String]) -> void:
	var previous := _slots
	_slots = {}
	_occupants.clear()
	floor_count = 1
	# Permit holes across ordinary churn, but not whole towers of empty rooms.
	var capacity := (ceili(leads.size() / float(DESKS)) + SPARE_FLOORS) * DESKS
	for key in leads:
		if previous.has(key) and previous[key] < capacity:
			_seat(key, previous[key])
	var vacancy := 0
	for key in leads:
		if _slots.has(key):
			continue
		while _occupants.has(vacancy):
			vacancy += 1
		_seat(key, vacancy)


# Follow each chain once. Only cycle members can represent a loop, never a
# descendant that happens to sort before them in a partial roster.
func _resolve(key: String, agents: Dictionary) -> String:
	var path: Dictionary[String, int] = {}
	while not _leads.has(key):
		if path.has(key):
			key = path.keys().slice(path[key]).min()
			break
		path[key] = path.size()
		var row: Dictionary = agents[key]
		var parent: Variant = row.get("parentKey")
		if not parent is String or not agents.has(parent):
			break
		var next: Dictionary = agents[parent]
		if row.get("machineId") != next.get("machineId"):
			break
		key = parent
	var lead: String = _leads.get(key, key)
	for member: String in path:
		_leads[member] = lead
	return lead


func lead_for(key: String) -> String:
	return _leads.get(key, "")


func helpers(lead: String) -> Array[String]:
	var group: Array[String] = []
	if _helpers.has(lead):
		group.assign(_helpers[lead])
	return group


func _seat(key: String, slot: int) -> void:
	_slots[key] = slot
	_occupants[slot] = key
	floor_count = maxi(floor_count, location(key).x)


func occupant(floor_number: int, desk_number: int) -> String:
	if floor_number < 1 or floor_number > floor_count or desk_number < 1 or desk_number > DESKS:
		return ""
	return _occupants.get((floor_number - 1) * DESKS + desk_number - 1, "")


func location(key: String) -> Vector2i:
	key = lead_for(key)
	if not _slots.has(key):
		return Vector2i.ZERO
	var slot := _slots[key]
	return Vector2i(1 + floori(slot / float(DESKS)), 1 + slot % DESKS)
