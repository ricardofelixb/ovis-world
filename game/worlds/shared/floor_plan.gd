extends NavigationMesh

## Shared walkable floor plan base class. Concrete worlds extend this script,
## call `build_navmesh()` in `_init()`, and override room/surface/partition queries.


func build_navmesh(bounds_x: Vector2, bounds_z: Vector2, static_blocks: Array[Rect2],
		partitions: Array[Rect2], stations: Array, pr_boards_list: Array) -> void:
	var blocks: Array[Rect2] = []
	blocks.append_array(static_blocks)
	blocks.append_array(partitions)
	for station: Vector3 in stations:
		var frame := Transform2D(deg_to_rad(-station.y), Vector2(station.x, station.z))
		# Keep the two stool pockets separate so the aisle runs up to the desk.
		for local: Rect2 in [Rect2(-1.4, -0.75, 2.8, 1.5), Rect2(-0.55, 0.5, 1.1, 0.7), Rect2(0, -1.15, 1.1, 0.65)]:
			blocks.append(snap_bounds(frame * local))
	for board: Vector3 in pr_boards_list:
		var frame := Transform2D(deg_to_rad(-board.y), Vector2(board.x, board.z))
		blocks.append(snap_bounds(frame * Rect2(-1.35, -0.45, 2.7, 0.9)))
	# Cut matching edges on adjacent faces so the funnel can cross open bays.
	var xs: Array[float] = [bounds_x.x, bounds_x.y]
	var zs: Array[float] = [bounds_z.x, bounds_z.y]
	for block in blocks:
		for edge: Vector2 in [block.position, block.end]:
			if edge.x not in xs:
				xs.append(edge.x)
			if edge.y not in zs:
				zs.append(edge.y)
	xs.sort()
	zs.sort()
	var points := PackedVector3Array()
	for z in zs:
		for x in xs:
			points.append(Vector3(x, 0, z))
	vertices = points
	var stride := xs.size()
	for j in zs.size() - 1:
		for i in stride - 1:
			var corner := Vector2(xs[i], zs[j])
			if not blocks.any(func(block: Rect2) -> bool: return block.has_point(corner)):
				var a := j * stride + i
				add_polygon(PackedInt32Array([a, a + 1, a + stride + 1, a + stride]))


# Whole 25 cm cells that cover the bounds.
static func snap_bounds(bounds: Rect2) -> Rect2:
	var corner := (bounds.position * 4).floor() / 4
	return Rect2(corner, (bounds.end * 4).ceil() / 4 - corner)


static func partition_bounds(partitions: Array) -> Array[AABB]:
	var bounds: Array[AABB] = []
	for wall: Rect2 in partitions:
		var face := wall.grow(-0.38) # Exclude the navmesh shoulder margin.
		bounds.append(AABB(Vector3(face.position.x, 0, face.position.y), Vector3(face.size.x, 3, face.size.y)))
	return bounds


## The room index at a floor position, or -1 between rooms.
func room_at(_point: Vector3) -> int:
	return -1


func surface(_point: Vector3) -> String:
	return "oak"


func opaque_partitions() -> Array[Rect2]:
	return []


func glass_partitions() -> Array[Rect2]:
	return []


func pr_boards() -> Array[Vector3]:
	return []


func doorway_wall(_barrier_is_solid: bool) -> Dictionary:
	return {}


func room_acoustics(_point: Vector3) -> Dictionary:
	return {"size": 0.22, "damping": 0.72, "wet_scale": 1.0}


func exit_waypoint(_start: Vector3, _goal: Vector3) -> PackedVector3Array:
	return PackedVector3Array()
