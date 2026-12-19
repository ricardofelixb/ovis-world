extends RefCounted

const ROOM := 4
const DESKS := 3 * ROOM
const SPARE_FLOORS := 2
const RECENT_LIMIT := 256

var floor_count := 1
var _owners: Dictionary[int, String] = {}
var _connected: Dictionary[String, bool] = {}
var _homes: Dictionary = {}  # Machine digest -> preferred primary floor, even when idle.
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
var _workspace_rooms: Dictionary = {}  # Workspace digest -> preferred primary room start.
var _path := ""


func configure(path: String) -> void:
	_path = path
	_homes.clear()
	_recent.clear()
	_waiting.clear()
	_workspace_rooms.clear()
	if path.is_empty():
		return
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > 1024 * 1024:
		return
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK or not json.data is Dictionary:
		return
	var data: Dictionary = json.data
	_read_preferences(data.get("homes"), _homes)
	_read_preferences(data.get("recent"), _recent)
	_read_preferences(data.get("active"), _waiting)
	_read_preferences(data.get("rooms"), _workspace_rooms, ROOM)


func _read_preferences(value: Variant, target: Dictionary, step := 1) -> void:
	if not value is Dictionary:
		return
	var entries: Dictionary = value
	for id: String in entries:
		if id.length() != 64 or not ("0x" + id).is_valid_hex_number(true) or not entries[id] is float:
			continue
		var slot: float = entries[id]
		if slot >= 0 and slot <= 1_000_000 and slot == floorf(slot) and int(slot) % step == 0:
			target[id] = int(slot)


func _workspace_id(project: Array) -> String:
	var machine: String = project[0]
	var workspace: String = project[1]
	if machine.strip_edges().is_empty() or workspace.strip_edges().is_empty():
		return ""
	return JSON.stringify([machine, workspace]).sha256_text()


# Confirmed conversation IDs win over mutable pane IDs. Otherwise a non-empty
# paneId provides a durable hashed seat identity for anonymous selections and
# terminals. Only SHA-256 digests ever leave memory.
func _identity(key: String, project: Array, row: Dictionary) -> Variant:
	var machine: String = project[0]
	if machine.strip_edges().is_empty() or row.get("key", key) != key:
		return [project, key]
	var prefix := "conv:%s:" % machine
	if key.begins_with(prefix) and not key.trim_prefix(prefix).strip_edges().is_empty() \
		and row.get("keyKind", "conv") == "conv":
		return JSON.stringify([project, key]).sha256_text()
	var pane: Variant = row.get("paneId")
	if pane is String:
		var pane_id := str(pane).strip_edges()
		if not pane_id.is_empty():
			return JSON.stringify(["pane", project, pane_id]).sha256_text()
	return [project, key]


func _sort_key(key: String, project: Array, row: Dictionary) -> String:
	var machine: String = project[0]
	if machine.strip_edges().is_empty() or row.get("key", key) != key:
		return key
	if key.begins_with("selection:") or key.begins_with("term:"):
		var pane: Variant = row.get("paneId")
		if pane is String:
			var pane_id := str(pane).strip_edges()
			if not pane_id.is_empty():
				return "pane:%s:%s" % [machine, pane_id]
	return key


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
			active[id] = _waiting[id]
	for id: Variant in _recent:
		if id is String and not active.has(id):
			recent[id] = _recent[id]
	if active.is_empty() and recent.is_empty() and _homes.is_empty() and _workspace_rooms.is_empty() and not FileAccess.file_exists(_path):
		return
	var file := FileAccess.open(_path, FileAccess.WRITE)
	if not file or not file.store_string(JSON.stringify({
		"active": active,
		"recent": recent,
		"homes": _homes,
		"rooms": _workspace_rooms,
	}, "", false)):
		push_warning("Could not save seating preferences")


func floor_machine(number: int) -> String:
	return _owners.get(number, "")


func reconcile(agents: Dictionary, hire := "", place := Vector2i.ZERO, machines := {}) -> void:
	var connected: Dictionary[String, bool] = {}
	for machine: String in machines:
		var pc: Dictionary = machines[machine]
		if pc.get("state") == "connected" and not machine.strip_edges().is_empty():
			connected[machine] = true
	_leads.clear()
	_helpers.clear()
	var leads: Array[String] = []
	var unsorted: Dictionary[String, Array] = {}
	var sort_keys: Dictionary[String, String] = {}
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
			var project: Array = [machine if machine is String else "", workspace if workspace is String else ""]
			leads.append(key)
			unsorted[key] = project
			sort_keys[key] = _sort_key(key, project, row)
		else:
			var group: Array = _helpers.get_or_add(lead, [])
			group.append(key)
	leads.sort_custom(func(a: String, b: String) -> bool:
		var sa: String = sort_keys[a]
		var sb: String = sort_keys[b]
		return sa < sb if sa != sb else a < b
	)
	var projects: Dictionary[String, Array] = {}
	for key: String in leads:
		projects[key] = unsorted[key]
	var slot := _slot(place.x, place.y)
	# A provisional key may have just left the roster. Never displace a
	# surviving occupant, even if two identities report the same pane.
	if not projects.has(hire) or slot < 0 or projects.has(_occupants.get(slot, "")) \
		or floor_machine(place.x).is_empty() or not _compatible(slot, projects[hire]):
		hire = ""
	if projects != _projects or connected != _connected or not hire.is_empty():
		_allocate(projects, agents, hire, slot, connected)
		_save()


func _compatible(slot: int, project: Array) -> bool:
	return _owners.get(1 + floori(slot / float(DESKS)), project[0]) == project[0] \
		and _rooms.get(slot - slot % ROOM, project) == project


func _allocate(projects: Dictionary[String, Array], agents: Dictionary, hire: String, slot: int, connected: Dictionary[String, bool]) -> void:
	# Bound sparse restores by whole floors, including machines without a lead.
	var rooms: Dictionary[String, int] = {}
	for machine in connected:
		rooms[machine] = 0
	var sizes: Dictionary[Array, int] = {}
	for project: Array in projects.values():
		var size: int = sizes.get(project, 0)
		if size % ROOM == 0:
			rooms[project[0]] = rooms.get(project[0], 0) + 1
		sizes[project] = size + 1
	rooms.sort()
	var capacity := SPARE_FLOORS * DESKS
	for count: int in rooms.values():
		capacity += maxi(1, ceili(count * ROOM / float(DESKS))) * DESKS
	_owners.clear()
	_keep_incumbents(projects, agents, capacity, hire, slot)
	var primary := _restore_homes(connected, capacity)
	_restore(_waiting, capacity, true)
	_restore(_recent, capacity, false)
	_fill_rooms(rooms.keys(), primary)
	_remember_homes(primary)
	_remember_workspace_rooms()
	_demote_waiting()
	_trim_stale()
	if not _owners.is_empty():
		floor_count = _owners.keys().max()
	# Sparse addresses are spare capacity of the next owner, not homes
	# that block reconnection. Assign these only after saving real claims.
	for number in range(floor_count - 1, 0, -1):
		_owners.get_or_add(number, _owners[number + 1])


# Keep idle incumbents before considering any reconnect or saved preference.
func _restore_homes(connected: Dictionary[String, bool], capacity: int) -> Dictionary:
	var primary := {}
	connected.sort()
	for machine in connected:
		if _connected.has(machine):
			var home: int = _homes[machine.sha256_text()]
			_owners[home] = machine
			primary[machine] = home
	_connected = connected
	for machine in connected:
		var home: int = _homes.get(machine.sha256_text(), 0)
		if home > 0 and home * DESKS <= capacity and not _owners.has(home):
			_owners[home] = machine
			primary[machine] = home
	return primary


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


func _restore(preferences: Dictionary, capacity: int, startup: bool) -> void:
	for key: String in _ids:
		var id: Variant = _ids[key]
		if _slots.has(key) or not preferences.has(id):
			continue
		var slot: int = preferences[id]
		if slot < capacity or not startup:
			preferences.erase(id)
		if slot < capacity and not _occupants.has(slot) and _compatible(slot, _projects[key]):
			_seat(key, slot)


func _demote_waiting() -> void:
	if _connected.is_empty():
		return
	var live := {}
	for id: Variant in _ids.values():
		live[id] = true
	for id: Variant in _waiting.keys():
		if live.has(id):
			continue
		var slot: int = _waiting[id]
		var owner: String = _owners.get(1 + floori(slot / float(DESKS)), "")
		if not owner.is_empty() and _connected.has(owner):
			_recent[id] = slot
			_waiting.erase(id)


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


func _fill_rooms(machines: Array, primary: Dictionary) -> void:
	var reserved := {}
	var reserved_rooms := {}
	var reserved_floors := {}
	for slot: int in _waiting.values():
		reserved[slot] = true
		reserved_rooms[slot - slot % ROOM] = true
		reserved_floors[1 + floori(slot / float(DESKS))] = true
	var vacant := {}
	var next := _allocate_homes(machines, primary, reserved_floors, reserved_rooms, vacant)
	var openings := _openings(reserved)
	var open_projects := {}
	for project: Array in _rooms.values():
		open_projects[project] = true
	for key in _projects:
		if _slots.has(key):
			continue
		var project := _projects[key]
		var starts: Array = vacant[project[0]]
		var start := _take_preferred_room(project, starts, open_projects, reserved_rooms)
		if start < 0:
			continue
		open_projects[project] = true
		var holes: Array = openings.get_or_add(project, [])
		holes.append_array(range(start, start + ROOM))
		var slot: int = holes.pop_front()
		_seat(key, slot)
	for key in _projects:
		if _slots.has(key):
			continue
		var project := _projects[key]
		var holes: Array = openings.get_or_add(project, [])
		if holes.is_empty():
			var starts: Array = vacant[project[0]]
			while _owners.has(next):
				next += 1
			var earlier_gap: bool = not _connected.has(project[0]) and not reserved_floors.has(next)
			if starts.is_empty() or (earlier_gap and next * DESKS <= starts[0]):
				_owners[next] = project[0]
				starts = range((next - 1) * DESKS, next * DESKS, ROOM) + starts
				vacant[project[0]] = starts
			var start := _take_preferred_room(project, starts, open_projects, reserved_rooms)
			if start < 0:
				start = starts.pop_front()
			open_projects[project] = true
			holes.append_array(range(start, start + ROOM))
		var slot: int = holes.pop_front()
		_seat(key, slot)


func _take_preferred_room(project: Array, starts: Array, open_projects: Dictionary, reserved_rooms: Dictionary) -> int:
	if open_projects.has(project):
		return -1
	var ws_id := _workspace_id(project)
	if ws_id.is_empty() or not _workspace_rooms.has(ws_id):
		return -1
	var preferred: int = _workspace_rooms[ws_id]
	var idx := starts.find(preferred)
	if idx < 0 or reserved_rooms.has(preferred):
		return -1
	starts.remove_at(idx)
	return preferred


func _allocate_homes(machines: Array, primary: Dictionary, reserved_floors: Dictionary,
		reserved_rooms: Dictionary, vacant: Dictionary) -> int:
	_owners.sort()
	for number in _owners:
		var machine := _owners[number]
		primary.get_or_add(machine, number)
		var starts: Array = vacant.get_or_add(machine, [])
		for start in range((number - 1) * DESKS, number * DESKS, ROOM):
			if not _rooms.has(start) and not reserved_rooms.has(start):
				starts.append(start)
	# Allocate missing homes before overflow. Skip a bounded number of
	# floors while their saved occupants have yet to report.
	var next := 1
	var skipped := 0
	for machine: String in machines:
		if primary.has(machine):
			continue
		while _owners.has(next) or (reserved_floors.has(next) and skipped < SPARE_FLOORS):
			if not _owners.has(next):
				skipped += 1
			next += 1
		_owners[next] = machine
		primary[machine] = next
		vacant[machine] = range((next - 1) * DESKS, next * DESKS, ROOM)
	return next


func _remember_homes(primary: Dictionary) -> void:
	var active := {}
	for machine in _connected:
		active[machine.sha256_text()] = primary[machine]
	for digest: String in _homes:
		if active.size() >= _connected.size() + RECENT_LIMIT:
			break
		if not _owners.has(_homes[digest]):
			active.get_or_add(digest, _homes[digest])
	_homes = active


func _remember_workspace_rooms() -> void:
	var active := {}
	var starts := _rooms.keys()
	starts.sort()
	for start: int in starts:
		var ws_id := _workspace_id(_rooms[start])
		if ws_id.is_empty():
			continue
		var target := start
		for slot in range(start, start + ROOM):
			var key: String = _occupants.get(slot, "")
			if not key.is_empty() and _waiting.has(_ids[key]):
				var pending: int = _waiting[_ids[key]]
				target = pending - pending % ROOM
				break
		if active.has(ws_id):
			if _workspace_rooms.get(ws_id, -1) == target:
				active[ws_id] = target
		elif active.size() < RECENT_LIMIT:
			active[ws_id] = target
	for digest: String in _workspace_rooms:
		if active.size() >= RECENT_LIMIT:
			break
		if active.has(digest):
			continue
		var start: int = _workspace_rooms[digest]
		if not _rooms.has(start):
			active[digest] = start
	_workspace_rooms = active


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
	_owners[location(key).x] = _projects[key][0]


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
