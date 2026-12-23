extends NavigationMesh

# X, yaw in degrees, Z. Marker order is also the address on the lift directory.
const STATIONS := [
	# Team room: keep the sightline to the first pennant clear from the cab.
	Vector3(5.2, 0, -3.65), Vector3(9.4, 0, -3.65), Vector3(5.6, 0, 1.25), Vector3(9.8, 0, 1.25),
	# Glass studio, two pairs facing the central aisle.
	Vector3(-5.4, 0, -3.65), Vector3(-9.6, 0, -3.65), Vector3(-5.4, 180, 1.25), Vector3(-9.6, 180, 1.25),
	# Quiet carrels behind the western stacks, facing across the window bays.
	Vector3(-21.2, -90, -3.65), Vector3(-26, 90, -3.65), Vector3(-21.2, -90, 1.65), Vector3(-26, 90, 1.65),
]

# X/Z extent of each room, four stations apiece. The lobby and gallery belong to none.
const ROOMS: Array[Rect2] = [
	Rect2(2.5, -7, 15.5, 10.5), Rect2(-11.75, -7, 8.5, 10.5), Rect2(-29, -7, 10.5, 12.5),
]

# X, yaw in degrees, Z of each room's pull request board, clear of the aisles.
const PR_BOARDS := [Vector3(12.3, -60, -3.6), Vector3(-11.35, 90, -1.15), Vector3(-27.6, 90, -1.0)]

# X/Z clearances including shoulders, on the navigation server's 25 cm grid.
const BLOCKS := [
	Rect2(-3.25, -4.75, 1.75, 2), Rect2(-1.75, -4.25, 3.5, 1.5), # olive and board
	Rect2(1.5, 0.5, 1.75, 1.75), Rect2(11.25, 2.5, 1.75, 1.75), # lobby and team ferns
	Rect2(13.25, -6.5, 1.75, 1.75), Rect2(13.5, -4.5, 2.5, 4.75), Rect2(15, 0, 1, 1.75), # east bay
	Rect2(-29, 5.5, 25.5, 1), Rect2(-3.5, 4.75, 2.5, 1.75), Rect2(1, 4.75, 15, 1.75), # gallery, cab and rack
	Rect2(-29, -4, 1.25, 6), Rect2(-19.5, -3.25, 1, 5.5), # carrel shelves
	Rect2(-18, -3.25, 5, 6), Rect2(-13, -1.75, 1, 3), # salon
	Rect2(-4.75, 2.5, 1.75, 1.75), Rect2(-20.5, 1.25, 1.75, 1.75), # planters
]
const OPAQUE_PARTITIONS := [
	Rect2(-19, -6.5, 1, 9), Rect2(-19, 4.5, 1, 1), # library partition and jamb
]
const GLASS_PARTITIONS := [
	Rect2(-12.25, -6.5, 1, 10.5), Rect2(-3.75, -6.5, 1, 10.5), # glass returns
	# Overlap the returns so removing shoulder clearance leaves no corner gaps.
	# The overlap is already blocked, so the walkable footprint is unchanged.
	Rect2(-12.25, 3, 3.75, 1), Rect2(-6.5, 3, 3.75, 1), # studio entrance
]
const PARTITIONS := OPAQUE_PARTITIONS + GLASS_PARTITIONS


## The room at a floor position, or -1 between rooms.
static func room_at(point: Vector3) -> int:
	for i in ROOMS.size():
		if ROOMS[i].has_point(Vector2(point.x, point.z)):
			return i
	return -1


func _init() -> void:
	var blocks: Array[Rect2] = []
	blocks.assign(BLOCKS + PARTITIONS)
	for station: Vector3 in STATIONS:
		var frame := Transform2D(deg_to_rad(-station.y), Vector2(station.x, station.z))
		# Keep the two stool pockets separate so the aisle runs up to the desk.
		for local: Rect2 in [Rect2(-1.4, -0.75, 2.8, 1.5), Rect2(-0.55, 0.5, 1.1, 0.7), Rect2(0, -1.15, 1.1, 0.65)]:
			blocks.append(_snapped(frame * local))
	for board: Vector3 in PR_BOARDS:
		var frame := Transform2D(deg_to_rad(-board.y), Vector2(board.x, board.z))
		blocks.append(_snapped(frame * Rect2(-1.35, -0.45, 2.7, 0.9)))
	# Cut matching edges on adjacent faces so the funnel can cross open bays.
	var xs: Array[float] = [-29.0, 16.0]
	var zs: Array[float] = [-6.5, 6.5]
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
static func _snapped(bounds: Rect2) -> Rect2:
	var corner := (bounds.position * 4).floor() / 4
	return Rect2(corner, (bounds.end * 4).ceil() / 4 - corner)


static func partition_bounds(partitions: Array) -> Array[AABB]:
	var bounds: Array[AABB] = []
	for wall: Rect2 in partitions:
		var face := wall.grow(-0.38) # Exclude the navmesh shoulder margin.
		bounds.append(AABB(Vector3(face.position.x, 0, face.position.y), Vector3(face.size.x, 3, face.size.y)))
	return bounds


static func surface(point: Vector3) -> String:
	var p := Vector2(point.x, point.z)
	if Rect2(-17.33, -2.175, 4.86, 4.39).has_point(p) or Rect2(13.67, -4.895, 2.56, 4.55).has_point(p):
		return "rug"
	return "travertine" if p.y > 4.7 else "oak"
