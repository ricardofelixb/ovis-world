extends "res://worlds/shared/floor_plan.gd"

# X, yaw in degrees, Z. Matches art/vinter/build_cabin.py DESK_SLOTS.
const STATIONS := [
	# Glacier Hall: four east desks facing the frozen lake & east pine nook.
	Vector3(5.2, 0, -3.65), Vector3(9.4, 0, -3.65), Vector3(5.6, 0, 1.25), Vector3(9.8, 0, 1.25),
	# Timber Loft: four central-west desks beneath the cross-gable cedar trusses.
	Vector3(-5.4, 0, -3.65), Vector3(-9.6, 0, -3.65), Vector3(-5.4, 180, 1.25), Vector3(-9.6, 180, 1.25),
	# Hearth Study: four quiet desks behind the double-sided walnut library & stone hearth lounge.
	Vector3(-21.2, -90, -3.65), Vector3(-26.0, 90, -3.65), Vector3(-21.2, -90, 1.65), Vector3(-26.0, 90, 1.65),
]

# X/Z extent of each room, four stations apiece. Arrival nave & fireside lounge sit between zones.
const ROOMS: Array[Rect2] = [
	Rect2(2.85, -6.8, 14.35, 10.6),
	Rect2(-12.2, -6.8, 9.35, 10.6),
	Rect2(-29.5, -6.8, 10.9, 13.6),
]
const ROOM_NAMES := ["Glacier Hall", "Timber Loft", "Hearth Study"]

# X/Z clearances including shoulders, on the navigation server's 25 cm grid.
const BLOCKS := [
	# Operations board monolith at (0.0, -3.50) and foreground nave columns at (+-2.85, 1.0)
	Rect2(-1.75, -4.0, 3.5, 1.0),
	Rect2(-3.25, 0.5, 0.75, 1.0),
	Rect2(2.5, 0.5, 0.75, 1.0),
	# Settings totem (-1.75, 6.20), lift totem (2.35, 5.25), server rack console (5.60, 5.85)
	Rect2(-2.25, 5.5, 1.0, 0.75),
	Rect2(1.75, 4.75, 1.25, 1.0),
	Rect2(4.0, 5.25, 3.25, 1.25),
	# Fireside Lounge seating & fluted cedar coffee table (Salon)
	Rect2(-17.75, -2.75, 4.75, 5.25),
	# Stacked Alpine Stone Hearth, cantilevered slate bench & firewood alcove (X in [-18.38..-13.78], Z in [5.22..6.26])
	Rect2(-18.5, 4.75, 5.25, 1.75),
	# East Pine Lounge Nook + Cast-Iron Wood Stove & slate pad at (16.05, -4.15)
	Rect2(13.25, -5.0, 3.25, 5.75),
	# 12 ribbed charcoal stoneware planter pots clear of walkways
	Rect2(-3.0, -5.75, 1.0, 1.0),
	Rect2(2.0, -5.75, 1.0, 1.0),
	Rect2(2.0, 1.25, 1.0, 1.0),
	Rect2(-3.0, 1.25, 1.0, 1.0),
	Rect2(13.25, -6.0, 1.25, 1.0),
	Rect2(15.25, 1.25, 1.25, 1.0),
	Rect2(-5.0, 4.25, 1.25, 1.0),
	Rect2(-12.0, 4.25, 1.0, 1.0),
	Rect2(-13.75, -5.75, 1.0, 1.0),
	Rect2(-18.75, -5.25, 1.25, 1.0),
	Rect2(-28.75, -6.0, 1.25, 1.0),
	Rect2(-28.75, 4.75, 1.25, 1.0),
]

# Only the slot past the operations board connects to the deck. FloorPlan
# includes every block edge in its grid, even the pots west of the floor.
const PORCH := Rect2(0.0, -10.25, 6.0, 4.05)
const FIRE := Vector3(3.75, 0.61, -9.49)
const PERIMETER := [
	Rect2(-28.75, -9.75, 0.5, 16.25),
	Rect2(-28.25, 6.0, 44.75, 0.5),
	Rect2(-28.25, -6.75, 29.0, 1.0),
	Rect2(1.5, -6.75, 15.0, 1.0),
	Rect2(-28.25, -9.75, 28.75, 3.0),
	Rect2(5.5, -9.75, 11.0, 3.0),
	Rect2(2.0, -8.25, 3.5, 1.5), # Chairs and tea table
	Rect2(3.0, -9.75, 1.5, 1.0), # Fire bowl
]

# X, yaw in degrees, Z of each room's pull request board, clear of aisles, hearth, stove & columns.
const PR_BOARDS := [
	Vector3(14.65, -125, 3.75),
	Vector3(-7.5, 180, 5.10),
	Vector3(-27.6, 90, -1.65),
]

# Solid double-sided walnut library divider between Hearth Study desks & Fireside Lounge (X = -18.60).
const OPAQUE_PARTITIONS := [
	Rect2(-19.1, -2.1, 1.0, 3.6),
]

# Slatted pale-cedar & blackened-iron architectural zone screens (Cabin/Screens).
const GLASS_PARTITIONS := [
	Rect2(-12.7, -5.85, 1.0, 3.3),
	Rect2(-12.7, 2.55, 1.0, 3.2),
	Rect2(-4.25, 3.65, 1.0, 2.2),
	Rect2(3.05, 3.65, 1.0, 2.2),
	Rect2(3.05, -5.85, 1.0, 1.3),
]
const PARTITIONS := OPAQUE_PARTITIONS + GLASS_PARTITIONS

# Tufted Nordic wool hearth rug footprints (Cabin/Rugs).
const RUGS: Array[Rect2] = [
	Rect2(-17.925, -2.875, 4.85, 5.45),
	Rect2(13.325, -3.55, 2.45, 3.60),
	Rect2(-25.20, -2.10, 3.20, 2.20),
]

var _glass_door: Dictionary = {}


func _init() -> void:
	var static_blocks: Array[Rect2] = []
	static_blocks.assign(BLOCKS + PERIMETER)
	var parts: Array[Rect2] = []
	for part: Rect2 in PARTITIONS:
		parts.append(snap_bounds(part))
	build_navmesh(Vector2(-28.25, 16.5), Vector2(-9.75, 6.0), static_blocks, parts, STATIONS, PR_BOARDS)
	var glass := partition_bounds(GLASS_PARTITIONS)
	_glass_door = {"wall": glass[0], "jamb": glass[1], "normal": Vector3.RIGHT, "axis": Vector3.BACK}


func is_outdoors(point: Vector3) -> bool:
	return PORCH.has_point(Vector2(point.x, point.z))


func room_at(point: Vector3) -> int:
	if is_outdoors(point):
		return -1
	for i in ROOMS.size():
		if ROOMS[i].has_point(Vector2(point.x, point.z)):
			return i
	return -1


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
		0: # Glacier Hall — high vaulted timber ceiling with lake-facing glazing
			return {"size": 0.20, "damping": 0.78, "wet_scale": 0.56}
		1: # Timber Loft — cross-gable beams & acoustic cedar slats
			return {"size": 0.22, "damping": 0.74, "wet_scale": 0.58}
		2: # Hearth Study — warm walnut bookcases & plush wool rugs
			return {"size": 0.14, "damping": 0.92, "wet_scale": 0.44}
	return {"size": 0.26, "damping": 0.70, "wet_scale": 0.62}


func exit_waypoint(start: Vector3, goal: Vector3) -> PackedVector3Array:
	if absf(start.x) <= 1.2 and start.z > 3.0 and absf(goal.x) > 3.5 and goal.z < -1.0:
		return PackedVector3Array([Vector3(0, 0, 0.5)])
	return PackedVector3Array()
