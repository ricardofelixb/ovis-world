extends RefCounted

const ROOM := 4
const DESKS := 3 * ROOM
const SPARE_FLOORS := 2
const RECENT_LIMIT := 256

var floor_count := 1
var _slots: Dictionary[String, int] = {}
var _occupants: Dictionary[int, String] = {}
var _leads: Dictionary[String, String] = {}
var _helpers: Dictionary[String, Array] = {}
var _projects: Dictionary[String, Array] = {}
var _rooms: Dictionary[int, Array] = {}
# Preference keys are either SHA-256 strings or session-only [project, key]
# tuples. Only the former can cross the file boundary.
var _ids: Dictionary = {}
var _recent: Dictionary = {}  # Vacated desks, never reserved.
var _waiting: Dictionary = {}  # Startup preferences not yet restored.
var _path := ""


func configure(path: String) -> void:
	_path = path
	_recent.clear()
	_waiting.clear()
	if path.is_empty():
		return
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > 1024 * 1024:
		return
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK or not json.data is Dictionary:
		return
	var data: Dictionary = json.data
	_read_preferences(data.get("recent"), _recent)
	_read_preferences(data.get("active"), _waiting)


func _read_preferences(value: Variant, target: Dictionary) -> void:
	if not value is Dictionary:
		return
	var entries: Dictionary = value
	for id: String in entries:
		if id.length() != 64 or not ("0x" + id).is_valid_hex_number(true) or not entries[id] is float:
			continue
		var slot: float = entries[id]
		if slot >= 0 and slot <= 1_000_000 and slot == floorf(slot):
			target[id] = int(slot)


# Anonymous selections also carry keyKind=conv. Never derive a surrogate
# from a binding, label, terminal or pane. Only confirmed IDs leave memory.
func _identity(key: String, project: Array, row: Dictionary) -> Variant:
	var machine: String = project[0]
	var prefix := "conv:%s:" % machine
	if not machine.strip_edges().is_empty() and key.begins_with(prefix) \
		and not key.trim_prefix(prefix).strip_edges().is_empty() \
		and row.get("key", key) == key and row.get("keyKind", "conv") == "conv":
		return JSON.stringify([project, key]).sha256_text()
	return [project, key]


func _save() -> void:
	if _path.is_empty():
		return
	var active := {}
	var recent := {}
	for key: String in _ids:
		if _ids[key] is String:
			active[_ids[key]] = _waiting.get(_ids[key], _slots[key])
	for id: Variant in _waiting:
		if id is String and not active.has(id):
			recent[id] = _waiting[id]
	for id: Variant in _recent:
		if id is String:
			recent[id] = _recent[id]
	if active.is_empty() and recent.is_empty() and not FileAccess.file_exists(_path):
		return
	var file := FileAccess.open(_path, FileAccess.WRITE)
	if not file or not file.store_string(JSON.stringify({"active": active, "recent": recent}, "", false)):
		push_warning("Could not save seating preferences")


func reconcile(agents: Dictionary, hire := "", place := Vector2i.ZERO) -> void:
	_leads.clear()
	_helpers.clear()
	var projects: Dictionary[String, Array] = {}
	var keys := agents.keys()
	keys.sort()
	for key: String in keys:
		var row: Dictionary = agents[key]
		if key.is_empty() or row.get("freshness", "live") != "live":
			continue
		var lead := _resolve(key, agents)
		if key == lead:
			var machine: Variant = row.get("machineId")
			var workspace: Variant = row.get("workspaceId")
			projects[key] = [machine if machine is String else "", workspace if workspace is String else ""]
		else:
			var group: Array = _helpers.get_or_add(lead, [])
			group.append(key)
	var slot := _slot(place.x, place.y)
	# A provisional key may have just left the roster. Never displace a
	# surviving occupant, even if two identities report the same pane.
	if not projects.has(hire) or slot < 0 or projects.has(_occupants.get(slot, "")) \
		or not _compatible(slot, projects[hire]):
		hire = ""
	if projects != _projects or not hire.is_empty():
		_allocate(projects, agents, hire, slot)
		_save()


func _compatible(slot: int, project: Array) -> bool:
	return _rooms.get(slot - slot % ROOM, project) == project


func _allocate(projects: Dictionary[String, Array], agents: Dictionary, hire: String, slot: int) -> void:
	var capacity := _restore_capacity(projects)
	_keep_incumbents(projects, agents, capacity, hire, slot)
	_restore(_waiting, capacity)
	_restore(_recent, capacity)
	_fill_rooms()
	_trim_stale()


# Bound sparse preferences, never live desks. Each project needs its own rooms.
func _restore_capacity(projects: Dictionary[String, Array]) -> int:
	var sizes: Dictionary[Array, int] = {}
	var capacity := SPARE_FLOORS * DESKS
	for project: Array in projects.values():
		var size: int = sizes.get(project, 0)
		if size % ROOM == 0:
			capacity += ROOM
		sizes[project] = size + 1
	return capacity


func _keep_incumbents(projects: Dictionary[String, Array], agents: Dictionary, capacity: int, hire: String, slot: int) -> void:
	var previous := _slots
	var old_projects := _projects
	for key in old_projects:
		if projects.get(key) != old_projects[key]:
			_recent[_ids[key]] = _waiting.get(_ids[key], previous[key])
			_waiting.erase(_ids[key])
	_ids.clear()
	_projects = projects
	_slots = {}
	_occupants.clear()
	_rooms.clear()
	floor_count = 1
	for key in projects:
		var row: Dictionary = agents[key]
		var id: Variant = _identity(key, projects[key], row)
		_ids[key] = id
		# A receipt can follow automatic allocation. Move only this lead, before
		# any saved preferences or simultaneous arrivals can claim its vacancy.
		if key == hire:
			_waiting.erase(id)
			_recent.erase(id)
			_seat(key, slot)
			continue
		# Keep even a temporary desk until its saved floor is in range.
		var can_restore: bool = _waiting.has(id) and _waiting[id] < capacity
		if old_projects.get(key) == projects[key] and not can_restore:
			_seat(key, previous[key])


func _restore(preferences: Dictionary, capacity: int) -> void:
	for key: String in _ids:
		var id: Variant = _ids[key]
		if _slots.has(key) or not preferences.has(id):
			continue
		var slot: int = preferences[id]
		preferences.erase(id)
		if slot >= capacity:
			_waiting[id] = slot
			continue
		if not _occupants.has(slot) and _compatible(slot, _projects[key]):
			_seat(key, slot)


func _trim_stale() -> void:
	for id: Variant in _recent.keys():
		if _occupants.has(_recent[id]):
			_recent.erase(id)
	if _waiting.size() + _recent.size() <= RECENT_LIMIT:
		return
	var stale := _waiting.duplicate()
	for id: Variant in _ids.values():
		stale.erase(id)
	stale.merge(_recent)
	for id: Variant in stale.keys().slice(0, maxi(0, stale.size() - RECENT_LIMIT)):
		_waiting.erase(id)
		_recent.erase(id)


func _openings(reserved: Dictionary) -> Dictionary[Array, Array]:
	var openings: Dictionary[Array, Array] = {}
	var rooms := _rooms.keys()
	rooms.sort()
	for start: int in rooms:
		var holes: Array = openings.get_or_add(_rooms[start], [])
		for slot in range(start, start + ROOM):
			if not _occupants.has(slot) and not reserved.has(slot):
				holes.append(slot)
	return openings


func _fill_rooms() -> void:
	var reserved := {}
	var reserved_rooms := {}
	for slot: int in _waiting.values():
		reserved[slot] = true
		reserved_rooms[slot - slot % ROOM] = true
	var openings := _openings(reserved)
	var vacant := 0
	var skipped := 0
	for key in _projects:
		if _slots.has(key):
			continue
		var holes: Array = openings.get_or_add(_projects[key], [])
		if holes.is_empty():
			while _rooms.has(vacant) or (reserved_rooms.has(vacant) and skipped < SPARE_FLOORS * DESKS):
				if not _rooms.has(vacant):
					skipped += ROOM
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
		if not parent is String or parent == "" or not agents.has(parent):
			break
		var next: Dictionary = agents[parent]
		if next.get("freshness", "live") != "live" or row.get("machineId") != next.get("machineId"):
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


func _slot(floor_number: int, desk_number: int) -> int:
	if floor_number < 1 or floor_number > floor_count or desk_number < 1 or desk_number > DESKS:
		return -1
	return (floor_number - 1) * DESKS + desk_number - 1


func occupant(floor_number: int, desk_number: int) -> String:
	return _occupants.get(_slot(floor_number, desk_number), "")


func room_project(floor_number: int, desk_number: int) -> Array[String]:
	var slot := _slot(floor_number, desk_number)
	var project: Array[String] = []
	var start := slot - slot % ROOM
	if slot >= 0 and _rooms.has(start):
		project.assign(_rooms[start])
	return project


func location(key: String) -> Vector2i:
	key = lead_for(key)
	if not _slots.has(key):
		return Vector2i.ZERO
	var slot := _slots[key]
	return Vector2i(1 + floori(slot / float(DESKS)), 1 + slot % DESKS)
