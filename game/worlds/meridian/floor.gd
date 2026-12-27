extends "res://worlds/shared/floor_plan.gd"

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
const ROOM_NAMES := ["Reading room", "Studio", "Gallery"]

# X/Z clearances including shoulders, on the navigation server's 25 cm grid.
const BALCONY := Rect2(-3, -11.5, 9, 4.5)
const BLOCKS := [
	# Fill the whole added strip except the sheltered deck and the two-bay slider.
	Rect2(-29, -11, 27.25, 3.5), Rect2(4.5, -11, 11.5, 3.5), # planters and beyond
	Rect2(-29, -7.5, 30.75, 1), Rect2(4, -7.5, 12, 1), # fixed glass and jambs
	Rect2(-1.75, -10.25, 3.25, 2.75), # armchairs and table
	Rect2(-3.25, -4.75, 1.75, 2), Rect2(-1.75, -4.25, 3.5, 1.5), # olive and board
	Rect2(1.5, 0.5, 1.75, 1.75), Rect2(11.25, 4.5, 1.75, 1.75), # lobby and team ferns
	Rect2(13.25, -6.5, 1.75, 1.75), Rect2(13.5, -4.5, 2.5, 4.75), Rect2(15, 0, 1, 1.75), # east bay
	Rect2(-29, 5.5, 25.5, 1), Rect2(-3.5, 4.75, 2.5, 1.75), Rect2(1, 4.75, 15, 1.75), # gallery, cab and rack
	Rect2(-29, -4, 1.25, 6), Rect2(-19.5, -3.25, 1, 5.5), # carrel shelves
	Rect2(-18, -3.25, 5, 6), Rect2(-13, -1.75, 1, 3), # salon
	Rect2(-4.75, 2.5, 1.75, 1.75), Rect2(-20.5, 1.25, 1.75, 1.75), # planters
]
# X, yaw in degrees, Z of each room's pull request board, clear of the aisles.
const PR_BOARDS := [Vector3(14.65, -125, 3.4), Vector3(-11.35, 90, -1.15), Vector3(-27.6, 90, -1.0)]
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

var _solid_door: Dictionary = {}
var _glass_door: Dictionary = {}


func _init() -> void:
	var static_blocks: Array[Rect2] = []
	static_blocks.assign(BLOCKS)
	var parts: Array[Rect2] = []
	parts.assign(PARTITIONS)
	build_navmesh(Vector2(-29.0, 16.0), Vector2(-11, 6.5), static_blocks, parts, STATIONS, PR_BOARDS)
	# A new x = 2 column would subdivide the entire office and reroute pets.
	# Inset only the two west jamb corners for shoulder clearance instead.
	var points := vertices
	for i in points.size():
		if points[i].x == 1.75 and points[i].z in [-7.5, -6.5]:
			points[i].x = 2
	vertices = points
	var solid := partition_bounds(OPAQUE_PARTITIONS)
	var glass := partition_bounds(GLASS_PARTITIONS)
	_solid_door = {"wall": solid[0], "jamb": solid[1], "normal": Vector3.RIGHT, "axis": Vector3.BACK}
	_glass_door = {"wall": glass[2], "jamb": glass[3], "normal": Vector3.BACK, "axis": Vector3.RIGHT}


func is_outdoors(point: Vector3) -> bool:
	return BALCONY.has_point(Vector2(point.x, point.z))


## The room at a floor position, or -1 between rooms.
func room_at(point: Vector3) -> int:
	for i in ROOMS.size():
		if ROOMS[i].has_point(Vector2(point.x, point.z)):
			return i
	return -1


func surface(point: Vector3) -> String:
	var p := Vector2(point.x, point.z)
	if Rect2(-17.33, -2.175, 4.86, 4.39).has_point(p) or Rect2(13.67, -4.895, 2.56, 4.55).has_point(p):
		return "rug"
	return "travertine" if p.y > 4.7 else "oak"


func opaque_partitions() -> Array[Rect2]:
	var out: Array[Rect2] = []
	out.assign(OPAQUE_PARTITIONS)
	return out


func glass_partitions() -> Array[Rect2]:
	var out: Array[Rect2] = []
	out.assign(GLASS_PARTITIONS)
	return out


func pr_boards() -> Array[Vector3]:
	var out: Array[Vector3] = []
	out.assign(PR_BOARDS)
	return out


func doorway_wall(barrier_is_solid: bool) -> Dictionary:
	return _solid_door if barrier_is_solid else _glass_door


func room_acoustics(point: Vector3) -> Dictionary:
	match room_at(point):
		1: # Glass studio
			return {"size": 0.32, "damping": 0.48, "wet_scale": 1.0}
		2: # Library
			return {"size": 0.15, "damping": 0.88, "wet_scale": 0.7}
	return super.room_acoustics(point)


func exit_waypoint(start: Vector3, goal: Vector3) -> PackedVector3Array:
	# Follow the brass line out of the lift before turning for the desk.
	if absf(start.x) <= 1 and start.z > 3 and goal.x > 3 and goal.z < -1:
		return PackedVector3Array([Vector3(0, 0, 0.5)])
	return PackedVector3Array()
