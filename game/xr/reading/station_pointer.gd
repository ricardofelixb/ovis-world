extends "res://core/interaction/pointer.gd"

# For worlds without Desktop's target registry. Rebuild on binder changes, not
# headset motion, and keep existing target references for unchanged identities.
const Binder = preload("res://core/presentation/desk_binder.gd")
const Desktop = preload("res://core/interaction/desktop.gd")
const FloorPlan = preload("res://worlds/shared/floor_plan.gd")
var _binder: Binder
var _people: Dictionary[String, Interactable] = {}


func _init(binder: Binder, room: Node3D) -> void:
	_binder = binder
	var plan := Binder.WorldContract.profile_of(room).floor_plan
	if plan:
		walls.append_array(FloorPlan.partition_bounds(plan.opaque_partitions()))
	binder.changed.connect(_refresh)
	_refresh()


# Accept targets from either registry. A reservation alone doesn't mean the
# agent has arrived, the helper is on this page or the screen has opened.
static func monitor(target: Interactable, binder: Binder, session: Binder.SessionState) -> MeshInstance3D:
	if not target or target.key.is_empty() or target.cycle_team.is_valid() or not is_instance_valid(target.desk):
		return null
	var key := target.key
	var stamp := binder.identity(key)
	if stamp.is_empty() or stamp != target.identity or binder.desk_for_agent(key) != target.desk:
		return null
	var station := binder.stations[binder.seating.location(key).y - 1]
	var lead := binder.seating.lead_for(key)
	if station.trip or station.key != lead or station.desk != target.desk:
		return null
	if key != lead and (not station.team or not station.team.targets().has(key)):
		return null
	if not _live_chain(session, key, lead):
		return null
	var screen := station.desk.get_node_or_null(^"monitor_surface") as MeshInstance3D
	return screen if screen and screen.is_visible_in_tree() else null


static func _live_chain(session: Binder.SessionState, key: String, lead: String) -> bool:
	while session.mirror.agents.has(key):
		var row: Dictionary = session.mirror.agents[key]
		var machine: Dictionary = session.mirror.machines.get(row.get("machineId"), {})
		if machine.get("state") != "connected" or machine.get("freshness") != "live" \
			or row.get("freshness") != "live" or not row.get("terminalId"):
			return false
		if key == lead:
			return true
		key = row.parentKey
	return false


func _refresh() -> void:
	var next: Dictionary[String, Interactable] = {}
	targets.clear()
	for station in _binder.stations:
		var desk := station.desk
		if not desk:
			continue
		var laptop := desk is Binder.Lounge
		if station.key.is_empty():
			# An empty desk keeps its monitor; an empty lounge has no laptop.
			if not laptop:
				var span := Desktop.VACANT_BOUNDS_SIZE
				var box := AABB(Desktop.VACANT_BOUNDS_CENTER - span / 2, span)
				_target("", desk, desk.global_transform * box, false).tabbable = false
			continue
		# Include the open glass beyond the front of the lounge seat.
		var center := Vector3(0, 0.78, 0.08) if laptop else Desktop.AGENT_BOUNDS_CENTER
		var size := Vector3(0.68, 0.86, 0.92) if laptop else Desktop.AGENT_BOUNDS_SIZE
		var bounds := desk.global_transform * AABB(center - size / 2, size)
		next[station.key] = _target(station.key, desk, bounds, false)
		if station.team:
			_helpers(station, next)
	_people = next


func _helpers(station: Binder.Station, next: Dictionary[String, Interactable]) -> void:
	var team := station.team.targets()
	for key in team:
		var span := Vector3(.15, .12, .07) if key == "+N" else Vector3(.18, .19, .16)
		var box := AABB(team[key].global_position - span / 2, span)
		if key == "+N":
			# A paging badge occludes the desk but isn't a terminal.
			_target("", station.desk, box, true)
		else:
			next[key] = _target(key, station.desk, box, true)


func _target(key: String, desk: Node3D, bounds: AABB, miniature: bool) -> Interactable:
	var stamp := _binder.identity(key)
	var target: Interactable = _people.get(key)
	if not target or target.identity != stamp or target.desk != desk:
		target = Interactable.new(bounds.get_center(), bounds.size)
		target.desk = desk
		target.key = key
		target.identity = stamp
		target.miniature = miniature
		if miniature:
			target.max_distance = Desktop.DESK_MAX_DISTANCE
	target.bounds = bounds
	targets.append(target)
	return target
