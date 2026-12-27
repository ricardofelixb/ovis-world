extends RefCounted

const FloorPlan = preload("res://worlds/shared/floor_plan.gd")
const Pointer = preload("res://core/interaction/pointer.gd")
const EPSILON := 0.015

var region: NavigationRegion3D
var plan: FloorPlan
var pointer: Pointer
var _partitions: Array[AABB]


func bind(walk: NavigationRegion3D, floor_plan: FloorPlan, interaction: Pointer) -> void:
	region = walk
	plan = floor_plan
	pointer = interaction
	_partitions = FloorPlan.partition_bounds(plan.opaque_partitions())
	_partitions.append_array(FloorPlan.partition_bounds(plan.glass_partitions()))
	for i in _partitions.size():
		_partitions[i] = region.global_transform * _partitions[i]


func map() -> RID:
	return region.get_navigation_map() if is_instance_valid(region) else RID()


func ready() -> bool:
	var active := map()
	return active.is_valid() and region.is_inside_tree() and region.enabled and plan == region.navigation_mesh \
		and NavigationServer3D.map_get_iteration_id(active) > 0


func ground(point: Vector3) -> Vector3:
	return Vector3(point.x, region.global_position.y, point.z)


func closest_point(point: Vector3) -> Vector3:
	return NavigationServer3D.map_get_closest_point(map(), point)


func on_floor(point: Vector3) -> bool:
	return point.is_finite() and closest_point(point).distance_to(point) <= EPSILON \
		and NavigationServer3D.map_get_closest_point_owner(map(), point) == region.get_rid() \
		and obstruction(point + Vector3.UP * EPSILON, point + Vector3.UP * 1.5) == null


func reachable(from: Vector3, to: Vector3) -> bool:
	if not on_floor(from) or not on_floor(to):
		return false
	for waypoint in plan.exit_waypoint(region.to_local(from), region.to_local(to)):
		var stop := region.to_global(waypoint)
		if _path_to(from, stop).is_empty():
			return false
		from = stop
	return not _path_to(from, to).is_empty()


func walk_step(from: Vector3, wanted: Vector3) -> Vector3:
	# The landing tolerance lets us approach an edge, not walk off it.
	var to := closest_point(wanted)
	if from.is_equal_approx(to) or to.distance_to(wanted) > EPSILON \
		or not on_floor(from) or not on_floor(to) or wall_between(from, to):
		return from
	var path := _path_to(from, to)
	# A short step still may not take a shortcut over a nav hole or around a corner.
	for point in path:
		if point.distance_to(Geometry3D.get_closest_point_to_segment(point, from, to)) > 0.002:
			return from
	return from if path.is_empty() else to


func _path_to(from: Vector3, to: Vector3) -> PackedVector3Array:
	var path := NavigationServer3D.map_get_path(map(), from, to, true, region.navigation_layers)
	if path.is_empty() or path[0].distance_to(from) > EPSILON or path[-1].distance_to(to) > EPSILON:
		return PackedVector3Array()
	return path


# The desktop pointer's live bounds are in world space. Add the plan's glass,
# which the desktop pointer deliberately sees through, as well as opaque walls.
func obstruction(from: Vector3, to: Vector3) -> Variant:
	var nearest: Variant = null
	var distance := INF
	for walls: Array[AABB] in [_partitions, pointer.walls]:
		for wall in walls:
			var hit: Variant = from if wall.has_point(from) else wall.intersects_segment(from, to)
			if hit is Vector3:
				var contact: Vector3 = hit
				var depth := from.distance_squared_to(contact)
				if depth < distance:
					nearest = hit
					distance = depth
	return nearest


func wall_between(from: Vector3, to: Vector3) -> bool:
	return obstruction(from + Vector3.UP, to + Vector3.UP) != null
