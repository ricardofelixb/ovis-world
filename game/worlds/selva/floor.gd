extends "res://worlds/shared/floor_plan.gd"

# X, yaw in degrees, Z. Matches art/selva/build_pavilion.py DESK_SLOTS.
const STATIONS := [
	# River Hall: four desks overlooking the emerald river & east lounge.
	Vector3(5.2, 0, -3.65), Vector3(9.4, 0, -3.65), Vector3(5.6, 0, 1.25), Vector3(9.8, 0, 1.25),
	# Canopy Veranda: two pairs facing the central promenade beneath the open eaves.
	Vector3(-5.4, 0, -3.65), Vector3(-9.6, 0, -3.65), Vector3(-5.4, 180, 1.25), Vector3(-9.6, 180, 1.25),
	# Bamboo Study: four quiet desks behind the timber library & reading salon.
	Vector3(-21.2, -90, -3.65), Vector3(-26.0, 90, -3.65), Vector3(-21.2, -90, 1.65), Vector3(-26.0, 90, 1.65),
]

# X/Z extent of each room, four stations apiece. Arrival & salon sit between zones.
const ROOMS: Array[Rect2] = [
	Rect2(2.85, -6.8, 14.35, 10.6),
	Rect2(-12.2, -6.8, 9.35, 10.6),
	Rect2(-29.5, -6.8, 10.9, 13.6),
]
const ROOM_NAMES := ["River Hall", "Canopy Veranda", "Bamboo Study"]

# X/Z clearances including shoulders, on the navigation server's 25 cm grid.
const BLOCKS := [
	# Only the opening between the north returns leads past the old perimeter.
	Rect2(-28.25, -12, 26.25, 6),
	Rect2(2, -12, 14.5, 6),
	# Suspended daybed and left-hand table. Walk round on the river hall side.
	Rect2(-2, -11, 3.25, 1.75),
	# Operations board monolith at (0.0, -3.50) and foreground nave columns at (+-2.85, 1.0)
	Rect2(-1.75, -4.0, 3.5, 1.0),
	Rect2(-3.25, 0.5, 0.75, 1.0),
	Rect2(2.5, 0.5, 0.75, 1.0),
	# Arrival water basin (-2.85, 4.85), settings totem (-1.75, 6.2), lift totem (2.35, 5.25), rack (5.6, 5.85)
	Rect2(-3.75, 4.25, 1.75, 1.5),
	Rect2(-2.25, 5.5, 1.0, 0.75),
	Rect2(1.75, 4.75, 1.25, 1.0),
	Rect2(4.0, 5.25, 3.25, 1.25),
	# Bamboo Study Reading Salon & South Salon Bookcase
	Rect2(-17.75, -2.75, 4.75, 5.25),
	Rect2(-18.5, 5.5, 6.0, 0.75),
	# East River Hall Lounge Nook
	Rect2(13.25, -4.25, 3.25, 5.0),
	# Planter pots & potted botany clear of aisles
	Rect2(-3.0, -5.75, 1.0, 1.0),
	Rect2(2.0, -5.75, 1.0, 1.0),
	Rect2(2.0, 1.25, 1.0, 1.0),
	Rect2(-3.25, -2.0, 1.0, 1.0),
	Rect2(13.5, -6.0, 1.0, 1.0),
	Rect2(15.25, 1.25, 1.25, 1.0),
	Rect2(11.25, 4.25, 1.75, 1.75), # River Hall monstera
	Rect2(-4.75, 4.25, 1.0, 1.0),
	Rect2(-12.0, 4.25, 1.0, 1.0),
	Rect2(-13.75, -5.75, 1.0, 1.0),
	Rect2(-18.75, -5.25, 1.25, 1.0),
	Rect2(3.0, 2.0, 0.75, 0.75),
	Rect2(-4.25, -5.75, 1.0, 1.0),
]

# X, yaw in degrees, Z of each room's pull request board, clear of aisles & columns.
const PR_BOARDS := [
	Vector3(14.65, -125, 3.75),
	Vector3(-7.5, 180, 5.10),
	Vector3(-27.6, 90, -1.65),
]

# Solid double-sided timber library divider between Study desks & Salon (X = -18.6).
const OPAQUE_PARTITIONS := [
	Rect2(-19.1, -2.1, 1.0, 3.6),
]

# Architectural slatted bamboo-and-teak zone privacy screens (SM_Screens).
const GLASS_PARTITIONS := [
	Rect2(-12.7, -5.85, 1.0, 3.3),
	Rect2(-12.7, 2.55, 1.0, 3.2),
	Rect2(-4.25, 3.65, 1.0, 2.2),
	Rect2(3.05, 3.65, 1.0, 2.2),
	Rect2(3.05, -5.85, 1.0, 1.3),
]
const PARTITIONS := OPAQUE_PARTITIONS + GLASS_PARTITIONS

# Woven natural jute rug footprints (SM_Rugs).
const RUGS: Array[Rect2] = [
	Rect2(-17.85, -2.90, 4.70, 5.10),
	Rect2(13.425, -4.075, 2.75, 4.55),
	Rect2(-25.20, -2.10, 3.20, 2.20),
]

var _glass_door: Dictionary = {}


func _init() -> void:
	var static_blocks: Array[Rect2] = []
	static_blocks.assign(BLOCKS)
	var parts: Array[Rect2] = []
	for part: Rect2 in PARTITIONS:
		parts.append(snap_bounds(part))
	build_navmesh(Vector2(-28.25, 16.5), Vector2(-12.0, 6.0), static_blocks, parts, STATIONS, PR_BOARDS)
	var glass := partition_bounds(GLASS_PARTITIONS)
	_glass_door = {"wall": glass[0], "jamb": glass[1], "normal": Vector3.RIGHT, "axis": Vector3.BACK}


func room_at(point: Vector3) -> int:
	for i in ROOMS.size():
		if ROOMS[i].has_point(Vector2(point.x, point.z)):
			return i
	return -1


func is_outdoors(point: Vector3) -> bool:
	return absf(point.x) <= 2.55 and point.z <= -7.55 and point.z >= -12.55


func surface(point: Vector3) -> String:
	if is_outdoors(point):
		return "oak"
	var p := Vector2(point.x, point.z)
	for rug: Rect2 in RUGS:
		if rug.has_point(p):
			return "rug"
	return "travertine" if p.x >= -2.85 and p.x <= 2.85 else "oak"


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
	return {} if barrier_is_solid else _glass_door


func room_acoustics(point: Vector3) -> Dictionary:
	match room_at(point):
		0: # River Hall — open tropical pavilion overhanging the river
			return {"size": 0.18, "damping": 0.82, "wet_scale": 0.55}
		1: # Canopy Veranda — semi-screened open-air timber deck
			return {"size": 0.22, "damping": 0.76, "wet_scale": 0.62}
		2: # Bamboo Study — warm timber bookcases & woven jute rugs
			return {"size": 0.14, "damping": 0.90, "wet_scale": 0.48}
	return {"size": 0.24, "damping": 0.74, "wet_scale": 0.60}


func exit_waypoint(start: Vector3, goal: Vector3) -> PackedVector3Array:
	if absf(start.x) <= 1.2 and start.z > 3.0 and absf(goal.x) > 3.5 and goal.z < -1.0:
		return PackedVector3Array([Vector3(0, 0, 0.5)])
	return PackedVector3Array()
