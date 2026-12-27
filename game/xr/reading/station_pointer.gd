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


func _refresh() -> void:
	var next: Dictionary[String, Interactable] = {}
	targets.clear()
	for station in _binder.stations:
		if station.key.is_empty() or not station.desk:
			continue
		var desk := station.desk
		var laptop := desk is Binder.Lounge
		# Include the open glass beyond the front of the lounge seat.
		var center := Vector3(0, 0.78, 0.08) if laptop else Desktop.AGENT_BOUNDS_CENTER
		var size := Vector3(0.68, 0.86, 0.92) if laptop else Desktop.AGENT_BOUNDS_SIZE
		var bounds := desk.global_transform * AABB(center - size / 2, size)
		next[station.key] = _target(station.key, desk, bounds, false)
		if not station.team:
			continue
		var team := station.team.targets()
		for key in team:
			var node := team[key]
			var span := Vector3(.15, .12, .07) if key == "+N" else Vector3(.18, .19, .16)
			var box := AABB(node.global_position - span / 2, span)
			if key == "+N":
				# A paging badge occludes the desk but isn't a terminal.
				_target("", desk, box, true)
			else:
				next[key] = _target(key, desk, box, true)
	_people = next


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
