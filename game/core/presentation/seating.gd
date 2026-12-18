extends RefCounted

const ROOM := 4
const DESKS := 3 * ROOM
const SPARE_FLOORS := 2

var floor_count := 1
var _slots: Dictionary[String, int] = {}
var _occupants: Dictionary[int, String] = {}
var _leads: Dictionary[String, String] = {}
var _helpers: Dictionary[String, Array] = {}
var _projects: Dictionary[String, Array] = {}
var _rooms: Dictionary[int, Array] = {}


func reconcile(agents: Dictionary) -> void:
	_leads.clear()
	_helpers.clear()
	var projects: Dictionary[String, Array] = {}
	var keys := agents.keys()
	keys.sort()
	for key: String in keys:
		var lead := _resolve(key, agents)
		if key == lead:
			var row: Dictionary = agents[key]
			projects[key] = [row.get("machineId", ""), row.get("workspaceId") if row.get("workspaceId") else ""]
		else:
			var group: Array = _helpers.get_or_add(lead, [])
			group.append(key)
	if projects != _projects:
		_allocate(projects)


func _allocate(projects: Dictionary[String, Array]) -> void:
	var previous := _slots
	var old_projects := _projects
	_projects = projects
	_slots = {}
	_occupants.clear()
	_rooms.clear()
	floor_count = 1
	# Count dedicated rooms, not just heads, when bounding empty floors.
	var sizes: Dictionary[Array, int] = {}
	var capacity := SPARE_FLOORS * DESKS
	for project: Array in projects.values():
		var size: int = sizes.get(project, 0)
		if size % ROOM == 0:
			capacity += ROOM
		sizes[project] = size + 1
	for key in projects:
		if old_projects.get(key) == projects[key] and previous[key] < capacity:
			_seat(key, previous[key])
	_fill_rooms()


func _fill_rooms() -> void:
	var openings: Dictionary[Array, Array] = {}
	var rooms := _rooms.keys()
	rooms.sort()
	for start: int in rooms:
		var holes: Array = openings.get_or_add(_rooms[start], [])
		for slot in range(start, start + ROOM):
			if not _occupants.has(slot):
				holes.append(slot)
	var vacant := 0
	for key in _projects:
		if _slots.has(key):
			continue
		var holes: Array = openings.get_or_add(_projects[key], [])
		if holes.is_empty():
			while _rooms.has(vacant):
				vacant += ROOM
			holes.append_array(range(vacant, vacant + ROOM))
		var slot: int = holes.pop_front()
		_seat(key, slot)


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
	_rooms[slot - slot % ROOM] = _projects[key]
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
