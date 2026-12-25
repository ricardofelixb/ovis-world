extends RefCounted

const FloorPlan = preload("res://worlds/shared/floor_plan.gd")

enum Barrier { CLEAR, GLASS, SOLID }
const CUTOFF_HZ: Array[float] = [20500.0, 3200.0, 1100.0]
const GAIN_DB: Array[float] = [0.0, -2.5, -6.0]
static var _plan: FloorPlan
static var _solid: Array[AABB] = []
static var _glass: Array[AABB] = []


static func configure(plan: FloorPlan) -> void:
	_plan = plan
	if plan:
		_solid = FloorPlan.partition_bounds(plan.opaque_partitions())
		_glass = FloorPlan.partition_bounds(plan.glass_partitions())
	else:
		_solid = []
		_glass = []


static func clear(plan: FloorPlan = null) -> void:
	if plan == null or _plan == plan:
		configure(null)


static func room_at(point: Vector3) -> int:
	return _plan.room_at(point) if _plan else -1


static func room_acoustics(point: Vector3) -> Dictionary:
	if _plan:
		return _plan.room_acoustics(point)
	return {"size": 0.22, "damping": 0.72, "wet_scale": 1.0}


# Project onto the floor plan. Count only the strongest barrier, even
# across the whole studio, so the distant carrels stay intelligible.
static func between(listener: Vector3, source: Vector3) -> Barrier:
	listener.y = 1.0
	source.y = 1.0
	for wall in _solid:
		if wall.intersects_segment(listener, source) != null:
			return Barrier.SOLID
	for pane in _glass:
		if pane.intersects_segment(listener, source) != null:
			return Barrier.GLASS
	return Barrier.CLEAR


# Sample a narrow fan toward the doorway. Only a path that clears every
# partition restores detail. A second pane can't cancel the first one.
static func doorway_leak(listener: Vector3, source: Vector3, barrier: Barrier) -> float:
	if barrier == Barrier.CLEAR or not _plan:
		return 0.0
	var door := _plan.doorway_wall(barrier == Barrier.SOLID)
	if door.is_empty():
		return 0.0
	var wall: AABB = door["wall"]
	var jamb: AABB = door["jamb"]
	var normal: Vector3 = door["normal"]
	var axis: Vector3 = door["axis"]
	var middle := wall.get_center().dot(normal)
	if (listener.dot(normal) - middle) * (source.dot(normal) - middle) >= 0:
		return 0.0
	var center := (wall.end + jamb.position).dot(axis) * 0.5
	var ray := source - listener
	var crossing := listener + ray * ((middle - listener.dot(normal)) / ray.dot(normal))
	var reach := minf(0.55, absf(ray.dot(normal)) * 0.075)
	var spread := axis * clampf(center - crossing.dot(axis), -reach, reach)
	for i in range(1, 7):
		var shift := spread * (i / 6.0)
		if between(listener + shift, source + shift) == Barrier.CLEAR:
			return (7 - i) / 7.0
	return 0.0
