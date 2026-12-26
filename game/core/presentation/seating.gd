extends RefCounted

const ROOM := 4
const DESKS := 3 * ROOM
const LOUNGE_SEATS := 7
const SPARE_FLOORS := 2
const RECENT_LIMIT := 256

var floor_count := 1
var packing_held := false # A move waits for the pinned lead to be released.
var _pinned := ""
var _owners: Dictionary[int, String] = {}
var _floor_ids: Dictionary[int, int] = {}  # A floor keeps its id when others drop.
var _last_floor_id := 0
var _connected: Dictionary[String, bool] = {}
var _homes: Dictionary = {}  # Machine digest -> stable order rank.
var _ranks: Dictionary[String, int] = {}
var _slots: Dictionary[String, int] = {}
var _local_slots: Dictionary[String, int] = {}
# A break keeps its old slot as a return preference only. It never reserves
# a desk or changes the saved twelve-desk address format.
var _breaks: Dictionary[String, int] = {}
var _occupants: Dictionary[int, String] = {}
var _leads: Dictionary[String, String] = {}
var _helpers: Dictionary[String, Array] = {}
var _projects: Dictionary[String, Array] = {}
var _rooms: Dictionary[int, Array] = {}
# Preference keys are either SHA-256 strings or session-only [project, key]
# tuples. Only the former can cross the file boundary.
var _ids: Dictionary = {}
var _recent: Dictionary = {}  # Vacated machine-local desks, never reserved.
var _recent_owners: Dictionary = {}  # Vacated lead id -> machine id or digest.
var _waiting: Dictionary = {}  # Startup machine-local preferences not yet restored.
var _waiting_owners: Dictionary = {}  # Waiting lead digest -> machine digest.
var _workspace_rooms: Dictionary = {}  # Workspace digest -> preferred local room start.
var _path := ""


func configure(path: String) -> void:
	_path = path
	_homes.clear()
	_ranks.clear()
	_recent.clear()
	_recent_owners.clear()
	_waiting.clear()
	_waiting_owners.clear()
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
	_read_owners(data.get("owners"), _waiting_owners)


func _valid_digest(text: Variant) -> bool:
	if not text is String:
		return false
	var s: String = text
	return s.length() == 64 and ("0x" + s).is_valid_hex_number(true)


func _read_preferences(value: Variant, target: Dictionary, step := 1) -> void:
	if not value is Dictionary:
		return
	var entries: Dictionary = value
	for id: String in entries:
		if not _valid_digest(id) or not entries[id] is float:
			continue
		var slot: float = entries[id]
		if slot >= 0 and slot <= 1_000_000 and slot == floorf(slot) and int(slot) % step == 0:
			target[id] = int(slot)


func _read_owners(value: Variant, target: Dictionary) -> void:
	if not value is Dictionary:
		return
	var entries: Dictionary = value
	for id: Variant in entries:
		if _valid_digest(id) and _valid_digest(entries[id]):
			target[id] = entries[id]


func _workspace_id(project: Array) -> String:
	var machine: String = project[0]
	var workspace: String = project[1]
	if machine.strip_edges().is_empty() or workspace.strip_edges().is_empty():
		return ""
	return JSON.stringify([machine, workspace]).sha256_text()


func _pane_id(row: Dictionary) -> String:
	var pane: Variant = row.get("paneId")
	return str(pane).strip_edges() if pane is String else ""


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
	var pane_id := _pane_id(row)
	if not pane_id.is_empty():
		return JSON.stringify(["pane", project, pane_id]).sha256_text()
	return [project, key]


func _sort_key(key: String, project: Array, row: Dictionary) -> String:
	var machine: String = project[0]
	if machine.strip_edges().is_empty() or row.get("key", key) != key:
		return key
	if key.begins_with("selection:") or key.begins_with("term:"):
		var pane_id := _pane_id(row)
		if not pane_id.is_empty():
			return "pane:%s:%s" % [machine, pane_id]
	return key


func _save() -> void:
	if _path.is_empty():
		return
	var active := {}
	var owners := {}
	var recent := {}
	for key: String in _ids:
		if _ids[key] is String and not _breaks.has(key):
			var id: String = _ids[key]
			active[id] = _waiting.get(id, _local_slots[key])
			var machine: String = _projects[key][0]
			if not machine.strip_edges().is_empty():
				owners[id] = machine.sha256_text()
	for id: Variant in _waiting:
		if id is String and not active.has(id):
			active[id] = _waiting[id]
			if _waiting_owners.has(id):
				owners[id] = _waiting_owners[id]
	for id: Variant in _recent:
		if id is String and not active.has(id):
			recent[id] = _recent[id]
	if active.is_empty() and recent.is_empty() and _homes.is_empty() \
		and _workspace_rooms.is_empty() and not FileAccess.file_exists(_path):
		return
	var file := FileAccess.open(_path, FileAccess.WRITE)
	if not file or not file.store_string(JSON.stringify({
		"active": active,
		"owners": owners,
		"recent": recent,
		"homes": _homes,
		"rooms": _workspace_rooms,
	}, "", false)):
		push_warning("Could not save seating preferences")


func has_lounge_occupants() -> bool:
	return not _breaks.is_empty()


func floor_machine(number: int) -> String:
	return _owners.get(number, "")


func floor_ordinal(number: int) -> int:
	var owner := floor_machine(number)
	if owner.is_empty():
		return 0
	var part := 0
	for n in range(1, number + 1):
		if _owners.get(n, "") == owner:
			part += 1
	return part


func machine_floor(machine: String, ordinal: int, fallback := false) -> int:
	if machine.strip_edges().is_empty() or ordinal < 1:
		return 0
	var last := 0
	var part := 0
	for n in range(1, floor_count + 1):
		if _owners.get(n, "") != machine:
			continue
		last = n
		part += 1
		if part == ordinal:
			return n
	return last if fallback else 0


# Remember a floor across refreshes that may drop others and renumber it.
func bookmark(number: int) -> Array:
	return [_floor_ids.get(number, 0), floor_machine(number), floor_ordinal(number)]


# The bookmarked floor's number now. Once it is gone, zero or its machine's nearest floor.
func find_floor(mark: Array, fallback := false) -> int:
	for number in _floor_ids:
		if _floor_ids[number] == mark[0]:
			return number
	var machine: String = mark[1]
	var ordinal: int = mark[2]
	return machine_floor(machine, ordinal, true) if fallback else 0


# Packing never changes the address of the pinned lead, or of the lead it helps.
func reconcile(agents: Dictionary, hire := "", place := Vector2i.ZERO, machines := {}, pinned := "") -> void:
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
	var hire_local := -1
	# A provisional key may have just left the roster. Never displace a
	# surviving occupant, even if two identities report the same pane.
	if not projects.has(hire) or slot < 0 or projects.has(_occupants.get(slot, "")) \
		or floor_machine(place.x).is_empty() or not _compatible(slot, projects[hire]):
		hire = ""
	else:
		var ordinal := floor_ordinal(place.x)
		hire_local = (ordinal - 1) * DESKS + (place.y - 1)
	pinned = lead_for(pinned)
	if projects != _projects or connected != _connected or not hire.is_empty() \
		or (packing_held and pinned != _pinned):
		_pinned = pinned
		_allocate(projects, agents, hire, hire_local, connected)
		# Legacy seats without owners can become releasable once homes are known.
		if _demote_waiting():
			_allocate(projects, agents, "", -1, connected)
		_save()


func _compatible(slot: int, project: Array) -> bool:
	return _owners.get(1 + floori(slot / float(DESKS)), project[0]) == project[0] \
		and _rooms.get(slot - slot % ROOM, project) == project


func _allocate(projects: Dictionary[String, Array], agents: Dictionary, hire: String,
		hire_local: int, connected: Dictionary[String, bool]) -> void:
	var old_local_slots := _local_slots
	var old_projects := _projects
	for key in old_projects:
		if projects.get(key) != old_projects[key]:
			_breaks.erase(key)
			var prev_id: Variant = _ids[key]
			_recent[prev_id] = _waiting.get(prev_id, old_local_slots[key])
			var prev_machine: String = old_projects[key][0]
			if not prev_machine.strip_edges().is_empty():
				_recent_owners[prev_id] = prev_machine.sha256_text()
			_waiting.erase(prev_id)
			_waiting_owners.erase(prev_id)
	_ids.clear()
	_projects = projects
	_slots = {}
	_local_slots = {}
	_occupants.clear()
	_rooms.clear()
	var old_ids: Dictionary[String, Array] = {}
	for number in _owners:
		var ids: Array = old_ids.get_or_add(_owners[number], [])
		ids.append(_floor_ids[number])
	_owners.clear()
	_floor_ids.clear()
	floor_count = 1
	packing_held = false
	_connected = connected
	var by_machine: Dictionary[String, Array] = {}
	for machine in connected:
		by_machine[machine] = []
	for key in projects:
		var project := projects[key]
		var row: Dictionary = agents[key]
		_ids[key] = _identity(key, project, row)
		var list: Array = by_machine.get_or_add(project[0], [])
		list.append(key)
	var ordered := _order_machines(by_machine.keys())
	# Release reported vacancies before allocating new leads against reservations.
	_demote_waiting()
	var building_floor := 1
	var below_pinned := not _pinned.is_empty()
	for machine: String in ordered:
		var m_leads: Array = by_machine[machine]
		var ids: Array = old_ids.get(machine, [])
		var layout := _seat_machine(machine, m_leads, old_projects, old_local_slots, hire, hire_local,
			below_pinned, ids.size())
		var count: int = layout.floors
		var origins: Dictionary = layout.origins
		for local_f in count:
			_owners[building_floor + local_f] = machine
			var origin: int = origins.get(local_f, -1)
			if origin < 0 or origin >= ids.size():
				_last_floor_id += 1
				_floor_ids[building_floor + local_f] = _last_floor_id
			else:
				_floor_ids[building_floor + local_f] = ids[origin]
		for key: String in layout.slots:
			var local_s: int = layout.slots[key]
			var local_f := floori(local_s / float(DESKS))
			var global_s := (building_floor + local_f - 1) * DESKS + (local_s % DESKS)
			_local_slots[key] = local_s
			_slots[key] = global_s
			if key == _pinned:
				below_pinned = false
			if not _breaks.has(key):
				_occupants[global_s] = key
				_rooms[global_s - global_s % ROOM] = _projects[key]
		building_floor += count
	if not _owners.is_empty():
		floor_count = building_floor - 1
	_remember_homes()
	_remember_workspace_rooms()
	_trim_stale()


func _order_machines(machine_list: Array) -> Array[String]:
	var machines: Array[String] = []
	machines.assign(machine_list)
	machines.sort()
	var next_ranks: Dictionary[String, int] = {}
	var used_ranks := {}
	# Keep incumbents' relative order first.
	for m in machines:
		if _ranks.has(m):
			var rank: int = _ranks[m]
			next_ranks[m] = rank
			used_ranks[rank] = true
	# Restore saved order for returning machines if their rank is free and in range.
	var rank_limit := machines.size() + SPARE_FLOORS
	for m in machines:
		if next_ranks.has(m) or m.strip_edges().is_empty():
			continue
		var saved: int = _homes.get(m.sha256_text(), 0)
		if saved > 0 and saved <= rank_limit and not used_ranks.has(saved):
			next_ranks[m] = saved
			used_ranks[saved] = true
	# Reserve ranks of unconnected machines that still have waiting active seats.
	var reserved_ranks := {}
	for owner_digest: Variant in _waiting_owners.values():
		if owner_digest is String and _homes.has(owner_digest):
			reserved_ranks[_homes[owner_digest]] = true
	var next_rank := 1
	for m in machines:
		if next_ranks.has(m):
			continue
		while used_ranks.has(next_rank) or reserved_ranks.has(next_rank):
			next_rank += 1
		next_ranks[m] = next_rank
		used_ranks[next_rank] = true
		next_rank += 1
	_ranks = next_ranks
	machines.sort_custom(func(a: String, b: String) -> bool:
		var ra: int = next_ranks[a]
		var rb: int = next_ranks[b]
		return ra < rb if ra != rb else a < b
	)
	return machines


func _seat_machine(machine: String, m_leads: Array, old_projects: Dictionary,
		old_local_slots: Dictionary, hire: String, hire_local: int, below_pinned: bool,
		previous_floors: int) -> Dictionary:
	if m_leads.is_empty():
		return {"floors": 1, "slots": {}, "origins": {0: 0}}
	var resting := {}
	if not _breaks.is_empty():
		m_leads = m_leads.duplicate()
		for key: String in m_leads:
			if _breaks.has(key):
				if key == hire:
					_breaks.erase(key)
				else:
					resting[key] = old_local_slots[key]
		for key: String in resting:
			m_leads.erase(key)
	var ws_counts := {}
	var room_count := 0
	for key: String in m_leads:
		var project: Array = _projects[key]
		var n: int = ws_counts.get(project, 0)
		if n % ROOM == 0:
			room_count += 1
		ws_counts[project] = n + 1
	var capacity := (maxi(1, ceili(room_count * ROOM / float(DESKS))) + SPARE_FLOORS) * DESKS
	var local_slots := {}
	var local_occupants := {}
	var local_rooms := {}
	var restored_waiting := {}
	var restored_recent := {}
	# 1. Place explicit hire receipt and keep surviving incumbents.
	for key: String in m_leads:
		var id: Variant = _ids[key]
		if key == hire and hire_local >= 0:
			_waiting.erase(id)
			_waiting_owners.erase(id)
			_recent.erase(id)
			_recent_owners.erase(id)
			_seat_local(key, hire_local, local_slots, local_occupants, local_rooms)
			continue
		var can_restore: bool = _waiting.has(id) and _waiting[id] < capacity
		if old_projects.get(key) == _projects[key] and not can_restore:
			var prev_slot: int = old_local_slots[key]
			_seat_local(key, prev_slot, local_slots, local_occupants, local_rooms)
	# 2. Restore startup waiting seats, then recently vacated seats.
	_restore_local(m_leads, _waiting, capacity, true, local_slots, local_occupants, local_rooms, restored_waiting)
	_restore_local(m_leads, _recent, capacity, false, local_slots, local_occupants, local_rooms, restored_recent)
	# A startup seat can put a floor's leads back above the number it was shown at.
	var shown_at := {}
	for key: String in local_slots:
		if key == hire or old_projects.get(key) != _projects[key]:
			continue
		var seat: int = local_slots[key]
		var shown: int = old_local_slots[key]
		var shown_floor := floori(shown / float(DESKS))
		if not shown_at.values().has(shown_floor):
			shown_at.get_or_add(floori(seat / float(DESKS)), shown_floor)
	# 3. Collect remaining waiting reservations for this machine.
	var m_digest := "" if machine.strip_edges().is_empty() else machine.sha256_text()
	var reserved := {}
	var reserved_rooms := {}
	var waiting_floors := {}
	var live_ids := {}
	for id: Variant in _ids.values():
		live_ids[id] = true
	for id: Variant in _waiting:
		if live_ids.has(id):
			continue
		var owner_digest: String = _waiting_owners.get(id, "")
		if (not m_digest.is_empty() and owner_digest == m_digest) \
			or (owner_digest.is_empty() and _connected.is_empty()):
			var s: int = _waiting[id]
			waiting_floors[floori(s / float(DESKS))] = true
			if s < capacity:
				reserved[s] = true
				reserved_rooms[s - s % ROOM] = true
	# Once everyone has reported, a saved seat beyond the building is only stale.
	if waiting_floors.is_empty():
		for key: String in m_leads:
			_waiting.erase(_ids[key])
			_waiting_owners.erase(_ids[key])
	# 4. Fill desks on existing floors before using a lounge or opening a floor.
	_fill_machine_rooms(m_leads, local_slots, local_occupants, local_rooms, reserved, reserved_rooms,
		resting, waiting_floors.is_empty())
	# 5. Pack overflow down onto earlier floors. A move can open a desk or room for the next.
	# Emptying a floor below the pinned lead would renumber the one it is on.
	var held_below := 0
	if resting.has(_pinned):
		held_below = resting[_pinned] - resting[_pinned] % DESKS
	elif local_slots.has(_pinned):
		held_below = local_slots[_pinned] - local_slots[_pinned] % DESKS
	elif below_pinned:
		# Don't hold new overflow floors, but protect old floors restored at a higher index.
		held_below = previous_floors * DESKS
		for floor_index: int in shown_at:
			held_below = maxi(held_below, (floor_index + 1) * DESKS)
	var move := _next_move(local_occupants, local_rooms, reserved, reserved_rooms, held_below)
	while not move.is_empty():
		for key in move:
			local_occupants.erase(local_slots[key])
			_seat_local(key, move[key], local_slots, local_occupants, local_rooms)
			# The packed desk replaces any saved one still waiting for its floor.
			var id: Variant = _ids[key]
			if restored_waiting.has(key) or _waiting.has(id):
				restored_waiting[key] = move[key]
				_waiting.erase(id)
				_waiting_owners.erase(id)
		local_rooms.clear()
		for slot: int in local_occupants:
			local_rooms[slot - slot % ROOM] = _projects[local_occupants[slot]]
		move = _next_move(local_occupants, local_rooms, reserved, reserved_rooms, held_below)
	if waiting_floors.is_empty() and (not restored_waiting.is_empty() or not restored_recent.is_empty()):
		var restored := restored_waiting.merged(restored_recent)
		var may_lounge := func(key: String) -> bool:
			return key != hire and key != _pinned and (restored.has(key) or old_projects.get(key) != _projects[key])
		_pack_saved_lounges(restored, local_slots, local_occupants, local_rooms, resting, held_below, may_lounge)
	# 6. Compact empty local floors so no empty gap floor ever remains.
	local_slots.merge(resting)
	var occupied_floors := {}
	for s: int in local_slots.values():
		occupied_floors[floori(s / float(DESKS))] = true
	var floor_list := occupied_floors.keys()
	floor_list.sort()
	var floor_map := {}
	var origins := {}
	for i in floor_list.size():
		var f: int = floor_list[i]
		floor_map[f] = i
		if shown_at.has(f) or not shown_at.values().has(f):
			origins[i] = shown_at.get(f, f)
	for key: String in local_slots.keys():
		var s: int = local_slots[key]
		var old_f := floori(s / float(DESKS))
		var new_f: int = floor_map[old_f]
		local_slots[key] = new_f * DESKS + (s % DESKS)
		# Keep restored overflow pending until the machine has reported. If its
		# original floor is still reachable later, keep that preference too.
		if restored_waiting.has(key) and old_f > 0 and not waiting_floors.is_empty():
			var id: Variant = _ids[key]
			_waiting[id] = restored_waiting[key] if _has_waiting_below(waiting_floors, old_f) else local_slots[key]
			if not m_digest.is_empty() and id is String:
				_waiting_owners[id] = m_digest
	return {"floors": floor_list.size(), "slots": local_slots, "origins": origins}


# The next lead or whole room to bring down a floor, as lead -> new local slot.
# Colleagues join their workspace's open desks before rooms fill vacant ones.
func _next_move(local_occupants: Dictionary, local_rooms: Dictionary, reserved: Dictionary,
		reserved_rooms: Dictionary, held_below: int) -> Dictionary[String, int]:
	var members: Dictionary[int, Array] = {}
	var slots := local_occupants.keys()
	slots.sort()
	for slot: int in slots:
		var room: Array = members.get_or_add(slot - slot % ROOM, [])
		room.append(local_occupants[slot])
	# Highest floor first, then the smallest room: it is the soonest to empty.
	var starts := members.keys()
	starts.sort_custom(func(a: int, b: int) -> bool:
		var fa := floori(a / float(DESKS))
		var fb := floori(b / float(DESKS))
		var na := members[a].size()
		var nb := members[b].size()
		return fa > fb if fa != fb else na < nb if na != nb else a < b
	)
	for start: int in starts:
		for slot in start - start % DESKS:
			if local_rooms.get(slot - slot % ROOM) != local_rooms[start] \
				or local_occupants.has(slot) or reserved.has(slot):
				continue
			for key: String in members[start]:
				if start >= held_below and key != _pinned:
					return {key: slot}
				packing_held = true
			break
	for start: int in starts:
		var ground := start - start % DESKS
		for vacant in range(0, ground, ROOM):
			if local_rooms.has(vacant) or reserved_rooms.has(vacant):
				continue
			var target := vacant - vacant % DESKS
			var neighbours := []
			for room in range(target, target + DESKS, ROOM):
				if local_rooms.has(room):
					neighbours.append(local_rooms[room])
			if neighbours.is_empty():
				continue # Dropping a wholly empty floor brings the rest down in place.
			if start < held_below or members[start].has(_pinned):
				packing_held = true
				break
			var chosen := start
			for other: int in starts:
				if other - other % DESKS == ground and neighbours.has(local_rooms[other]) \
					and not members[other].has(_pinned):
					chosen = other
					break
			var move: Dictionary[String, int] = {}
			for slot in range(chosen, chosen + ROOM):
				if local_occupants.has(slot):
					move[local_occupants[slot]] = vacant + slot % ROOM
			return move
	return {}


func _has_waiting_below(waiting_floors: Dictionary, floor_index: int) -> bool:
	for f: int in waiting_floors:
		if f < floor_index:
			return true
	return false


func _seat_local(key: String, slot: int, local_slots: Dictionary,
		local_occupants: Dictionary, local_rooms: Dictionary) -> void:
	local_slots[key] = slot
	local_occupants[slot] = key
	local_rooms[slot - slot % ROOM] = _projects[key]


func _restore_local(m_leads: Array, preferences: Dictionary, capacity: int, startup: bool,
		local_slots: Dictionary, local_occupants: Dictionary, local_rooms: Dictionary,
		restored: Dictionary) -> void:
	for key: String in m_leads:
		if local_slots.has(key):
			continue
		var id: Variant = _ids[key]
		if not preferences.has(id):
			continue
		var slot: int = preferences[id]
		if slot < capacity or not startup:
			preferences.erase(id)
			if startup:
				_waiting_owners.erase(id)
			else:
				_recent_owners.erase(id)
		var room_start := slot - slot % ROOM
		if slot < capacity and not local_occupants.has(slot) \
			and local_rooms.get(room_start, _projects[key]) == _projects[key]:
			_seat_local(key, slot, local_slots, local_occupants, local_rooms)
			restored[key] = slot


# Reclaim a floor created by restored desk preferences, but keep those desks
# on floors that still have a reason to exist. Never move an incumbent or a hire.
func _pack_saved_lounges(restored: Dictionary, local_slots: Dictionary, local_occupants: Dictionary,
		local_rooms: Dictionary, resting: Dictionary, held_below: int, may_lounge: Callable) -> void:
	var floors := {}
	for key: String in restored:
		var slot: int = local_slots[key]
		if slot >= held_below and slot >= DESKS:
			floors[slot - slot % DESKS] = true
	var starts := floors.keys()
	starts.sort()
	for start: int in starts:
		var end := start + DESKS
		if resting.values().any(func(home: int) -> bool: return home >= start and home < end):
			continue
		var moved: Array[String] = []
		var fits := true
		for slot in range(start, end):
			var key: String = local_occupants.get(slot, "")
			if key.is_empty():
				continue
			if not may_lounge.call(key) or not _seat_lounge(key, start, local_rooms, resting):
				fits = false
				break
			moved.append(key)
		if not fits:
			for key in moved:
				resting.erase(key)
				_breaks.erase(key)
			continue
		for key in moved:
			local_occupants.erase(local_slots[key])
			local_slots.erase(key)
		for room in range(start, end, ROOM):
			local_rooms.erase(room)


func _seat_lounge(key: String, before: int, local_rooms: Dictionary, resting: Dictionary) -> bool:
	var project: Array = _projects[key]
	if before == 0 or str(project[0]).strip_edges().is_empty() or str(project[1]).strip_edges().is_empty():
		return false
	var homes: Dictionary[int, int] = {}
	var occupied := {}
	for lead: String in resting:
		var home: int = resting[lead]
		var floor_start := home - home % DESKS
		occupied.get_or_add(floor_start, {})[_breaks[lead]] = true
		if _projects[lead] == project and floor_start < before:
			homes[floor_start] = home
	for start: int in local_rooms:
		if start < before and local_rooms[start] == project:
			var floor_start := start - start % DESKS
			var home: int = homes.get(floor_start, start)
			homes[floor_start] = mini(home, start)
	var floors := homes.keys()
	floors.sort()
	for floor_start: int in floors:
		var taken: Dictionary = occupied.get(floor_start, {})
		for number in range(DESKS + 1, DESKS + LOUNGE_SEATS + 1):
			if not taken.has(number):
				_breaks[key] = number
				resting[key] = homes[floor_start]
				return true
	return false


func _fill_machine_rooms(m_leads: Array, local_slots: Dictionary, local_occupants: Dictionary,
		local_rooms: Dictionary, reserved: Dictionary, reserved_rooms: Dictionary,
		resting: Dictionary, allow_lounge: bool) -> void:
	var openings := {}
	var room_keys := local_rooms.keys()
	room_keys.sort()
	var max_floor := 0
	for home: int in resting.values():
		max_floor = maxi(max_floor, floori(home / float(DESKS)))
	for start: int in room_keys:
		max_floor = maxi(max_floor, floori(start / float(DESKS)))
		var holes: Array = openings.get_or_add(local_rooms[start], [])
		for s in range(start, start + ROOM):
			if not local_occupants.has(s) and not reserved.has(s):
				holes.append(s)
	var open_projects := {}
	for project: Array in local_rooms.values():
		open_projects[project] = true
	var vacant_rooms: Array[int] = []
	for f in range(max_floor + 1):
		for start in range(f * DESKS, (f + 1) * DESKS, ROOM):
			if not local_rooms.has(start) and not reserved_rooms.has(start):
				vacant_rooms.append(start)
	var next_floor := max_floor + 1
	for key: String in m_leads:
		if local_slots.has(key):
			continue
		var project: Array = _projects[key]
		var start := _take_preferred_room(project, vacant_rooms, open_projects, reserved_rooms)
		if start < 0:
			continue
		open_projects[project] = true
		var holes: Array = openings.get_or_add(project, [])
		holes.append_array(range(start, start + ROOM))
		var first_hole: int = holes.pop_front()
		_seat_local(key, first_hole, local_slots, local_occupants, local_rooms)
	for key: String in m_leads:
		if local_slots.has(key):
			continue
		var project: Array = _projects[key]
		var holes: Array = openings.get_or_add(project, [])
		if holes.is_empty():
			if vacant_rooms.is_empty() and allow_lounge and _seat_lounge(key, next_floor * DESKS, local_rooms, resting):
				continue
			while vacant_rooms.is_empty():
				for start in range(next_floor * DESKS, (next_floor + 1) * DESKS, ROOM):
					if not reserved_rooms.has(start):
						vacant_rooms.append(start)
				next_floor += 1
			var start := _take_preferred_room(project, vacant_rooms, open_projects, reserved_rooms)
			if start < 0:
				start = vacant_rooms.pop_front()
			open_projects[project] = true
			holes.append_array(range(start, start + ROOM))
		var next_hole: int = holes.pop_front()
		_seat_local(key, next_hole, local_slots, local_occupants, local_rooms)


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


func _remember_homes() -> void:
	var active := {}
	var used_ranks := {}
	var durable_machines := {}
	for machine in _connected:
		durable_machines[machine] = true
	for key: String in _ids:
		if _ids[key] is String:
			var machine: String = _projects[key][0]
			if not machine.strip_edges().is_empty():
				durable_machines[machine] = true
	for machine: String in durable_machines:
		if not _ranks.has(machine):
			continue
		var rank: int = _ranks[machine]
		active[machine.sha256_text()] = rank
		used_ranks[rank] = true
	for digest: String in _homes:
		if active.size() >= durable_machines.size() + RECENT_LIMIT:
			break
		if not used_ranks.has(_homes[digest]):
			active.get_or_add(digest, _homes[digest])
	_homes = active


func _remember_workspace_rooms() -> void:
	var active := {}
	var by_machine_start: Dictionary = {}
	for key: String in _local_slots:
		var local_s: int = _local_slots[key]
		var start := local_s - local_s % ROOM
		var project: Array = _projects[key]
		var ws_id := _workspace_id(project)
		if ws_id.is_empty():
			continue
		var target := start
		if _waiting.has(_ids[key]):
			var pending: int = _waiting[_ids[key]]
			target = pending - pending % ROOM
		var targets_for_ws: Array = by_machine_start.get_or_add(ws_id, [])
		targets_for_ws.append(target)
	var ws_keys := by_machine_start.keys()
	ws_keys.sort()
	for ws_id: String in ws_keys:
		var targets: Array = by_machine_start[ws_id]
		targets.sort()
		var chosen: int = targets[0]
		var previous: int = _workspace_rooms.get(ws_id, -1)
		if targets.has(previous):
			chosen = previous
		if active.size() < RECENT_LIMIT:
			active[ws_id] = chosen
	for digest: String in _workspace_rooms:
		if active.size() >= RECENT_LIMIT:
			break
		if active.has(digest):
			continue
		active[digest] = _workspace_rooms[digest]
	_workspace_rooms = active


# Release startup seats whose machine has reported without them.
func _demote_waiting() -> bool:
	var released := false
	if _connected.is_empty():
		return released
	var live := {}
	for id: Variant in _ids.values():
		live[id] = true
	var connected_digests := {}
	for machine in _connected:
		connected_digests[machine.sha256_text()] = true
	var all_homes_connected := not _homes.is_empty()
	for digest: String in _homes:
		if not connected_digests.has(digest):
			all_homes_connected = false
			break
	for id: Variant in _waiting.keys():
		if live.has(id):
			continue
		var owner_digest: String = _waiting_owners.get(id, "")
		if connected_digests.has(owner_digest) or (owner_digest.is_empty() and all_homes_connected):
			_recent[id] = _waiting[id]
			if not owner_digest.is_empty():
				_recent_owners[id] = owner_digest
			_waiting.erase(id)
			_waiting_owners.erase(id)
			released = true
	return released


func _trim_stale() -> void:
	var occupied_local := {}
	for key: String in _local_slots:
		var machine: String = _projects[key][0]
		var digest := "" if machine.strip_edges().is_empty() else machine.sha256_text()
		occupied_local[[digest, _local_slots[key]]] = true
	for id: Variant in _recent.keys():
		var owner_digest: String = _recent_owners.get(id, "")
		if _waiting.has(id) or (not owner_digest.is_empty() and occupied_local.has([owner_digest, _recent[id]])):
			_recent.erase(id)
			_recent_owners.erase(id)
	if _waiting.size() + _recent.size() <= RECENT_LIMIT:
		return
	var stale := _waiting.duplicate()
	for id: Variant in _ids.values():
		stale.erase(id)
	stale.merge(_recent)
	for id: Variant in stale.keys().slice(0, maxi(0, stale.size() - RECENT_LIMIT)):
		_waiting.erase(id)
		_waiting_owners.erase(id)
		_recent.erase(id)
		_recent_owners.erase(id)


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


func _slot(floor_number: int, desk_number: int) -> int:
	if floor_number < 1 or floor_number > floor_count or desk_number < 1 or desk_number > DESKS:
		return -1
	return (floor_number - 1) * DESKS + desk_number - 1


func home(key: String) -> int:
	return 1 + _slots[key] % DESKS if _slots.has(key) else 0


func can_return(key: String, desk: int) -> bool:
	var slot := _slot(location(key).x, desk)
	return _breaks.has(key) and slot >= 0 and _compatible(slot, _projects[key])


func move_lead(key: String, destination: int) -> bool:
	if not _slots.has(key):
		return false
	var place := location(key)
	var source := _slots[key]
	if not _breaks.has(key):
		if destination <= DESKS or destination > DESKS + LOUNGE_SEATS or occupant(place.x, destination):
			return false
		_breaks[key] = destination
		_occupants.erase(source)
		var start := source - source % ROOM
		if not range(start, start + ROOM).any(func(slot: int) -> bool: return _occupants.has(slot)):
			_rooms.erase(start)
	else:
		if not can_return(key, destination):
			return false
		var target := _slot(place.x, destination)
		var other: String = _occupants.get(target, "")
		if other:
			_breaks[other] = _breaks[key]
		_breaks.erase(key)
		_local_slots[key] += target - source
		_slots[key] = target
		_occupants[target] = key
		_rooms[target - target % ROOM] = _projects[key]
	_waiting.erase(_ids[key])
	_waiting_owners.erase(_ids[key])
	_save()
	return true


func occupant(floor_number: int, desk_number: int) -> String:
	if desk_number > DESKS:
		for key in _breaks:
			if location(key) == Vector2i(floor_number, desk_number):
				return key
		return ""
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
	return Vector2i(1 + floori(slot / float(DESKS)), _breaks[key] if _breaks.has(key) else 1 + slot % DESKS)
