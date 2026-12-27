extends "res://worlds/shared/floor_plan.gd"

# X, yaw in degrees, Z. Matches art/costa/build_villa.py DESK_SLOTS.
const STATIONS := [
	# Sea Terrace: four east desks overlooking the turquoise cove & east sea-view lounge nook.
	Vector3(5.2, 0, -3.65), Vector3(9.4, 0, -3.65), Vector3(5.6, 0, 1.25), Vector3(9.8, 0, 1.25),
	# Arch Gallery: four central-west desks framed by whitewashed Cycladic arches & honey-cedar beams.
	Vector3(-5.4, 0, -3.65), Vector3(-9.6, 0, -3.65), Vector3(-5.4, 180, 1.25), Vector3(-9.6, 180, 1.25),
	# Cliff Study: four quiet desks behind the double-sided walnut library & Cycladic hearth lounge.
	Vector3(-21.2, -90, -3.65), Vector3(-26.0, 90, -3.65), Vector3(-21.2, -90, 1.65), Vector3(-26.0, 90, 1.65),
]

# X/Z extent of each room, four stations apiece. Arrival nave & fireside lounge sit between zones.
const ROOMS: Array[Rect2] = [
	Rect2(2.85, -6.8, 14.35, 10.6),
	Rect2(-12.2, -6.8, 9.35, 10.6),
	Rect2(-29.5, -6.8, 10.9, 13.6),
]
const ROOM_NAMES := ["Sea Terrace", "Arch Gallery", "Cliff Study"]

const WALK_BOUNDS := Rect2(-28.25, -9.25, 44.75, 15.25)

# X/Z clearances including shoulders, on the navigation server's 25 cm grid.
const BLOCKS := [
	# Operations board monolith at (0.0, -3.50) and foreground nave piers at (+-2.85, 1.0)
	Rect2(-1.75, -4.25, 3.5, 1.5),
	Rect2(-3.25, 0.5, 0.75, 1.0),
	Rect2(2.5, 0.5, 0.75, 1.0),
	# North piers beyond the terrace ends
	Rect2(-19.25, -5.75, 1.25, 0.25),
	Rect2(16.0, -5.75, 0.5, 0.25),
	# Settings totem (-1.75, 6.20), lift totem (2.35, 5.25), server rack console (5.60, 5.85)
	Rect2(-2.25, 5.5, 1.0, 0.75),
	Rect2(1.75, 4.75, 1.25, 1.0),
	Rect2(4.0, 5.25, 3.25, 1.25),
	# Fireside Lounge seating & fluted limestone coffee table (Salon)
	Rect2(-17.75, -2.75, 4.75, 5.25),
	# Cycladic sculpted lime-plaster hearth, limestone bench & olive-wood niche (X in [-18.18..-13.92], Z in [5.20..6.22])
	Rect2(-18.5, 4.75, 5.0, 1.75),
	# East Sea-View Lounge Nook (seating + fluted limestone coffee & side tables)
	Rect2(13.25, -4.25, 3.25, 4.75),
	# 12 hand-thrown terracotta & charcoal stoneware planter pots + companion amphora at (2.96, -5.05)
	Rect2(-3.0, -5.75, 1.0, 1.0),
	Rect2(2.0, -5.75, 1.5, 1.25),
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

# X, yaw in degrees, Z of each room's pull request board, clear of aisles, hearth, planters & piers.
const PR_BOARDS := [
	Vector3(14.65, -125, 3.75),
	Vector3(-7.5, 180, 5.10),
	Vector3(-27.6, 90, -1.65),
]

# Solid double-sided walnut library divider between Cliff Study desks & Fireside Lounge (X = -18.60).
const OPAQUE_PARTITIONS := [
	Rect2(-19.1, -2.1, 1.0, 3.6),
]

# Slatted honey-cedar & dark-bronze architectural zone screens (Villa/Screens).
const GLASS_PARTITIONS := [
	Rect2(-12.7, -5.85, 1.0, 3.3),
	Rect2(-12.7, 2.55, 1.0, 3.2),
	Rect2(-4.25, 3.65, 1.0, 2.2),
	Rect2(3.05, 3.65, 1.0, 2.2),
]
const PARTITIONS := OPAQUE_PARTITIONS + GLASS_PARTITIONS

# Sun-washed woven Mediterranean coastal rug footprints (Villa/Rugs).
const RUGS: Array[Rect2] = [
	Rect2(-17.925, -2.875, 4.85, 5.45),
	Rect2(13.325, -3.55, 2.45, 3.60),
	Rect2(-25.20, -2.10, 3.20, 2.20),
]

# One half of the mirrored pool deck. Keep a clear lane around the foot rails
# and a pocket between each pair of loungers, stopping short of the tea tray.
const DECK_BLOCKS := [
	Rect2(2.25, -7.0, 1.25, 1.5), # nave pier
	Rect2(6.75, -7.0, 1.5, 1.5), # gallery pier
	Rect2(2.5, -9.25, 2.0, 1.75), # stone cheek and lanterns
	Rect2(4.75, -7.75, 1.5, 1.0), # amphora
	Rect2(5.5, -8.75, 1.25, 1.0), # floor lantern
	Rect2(6.25, -9.0, 2.0, 2.25), # inner lounger
	Rect2(8.25, -8.0, 0.5, 1.25), # table
	Rect2(8.75, -9.0, 2.0, 2.25), # outer lounger
	Rect2(10.5, -8.75, 1.0, 2.0), # outer lantern and sealed pocket behind it
]

var _glass_door: Dictionary = {}


func _init() -> void:
	var static_blocks: Array[Rect2] = []
	# build_navmesh includes even outlying block edges. Clip the planters
	# and consoles first, or their edges extend the grid past the glazing.
	for block: Rect2 in BLOCKS:
		static_blocks.append(block.intersection(WALK_BOUNDS))
	static_blocks.append(Rect2(-28.25, -9.25, 16.75, 3.5))
	static_blocks.append(Rect2(11.5, -9.25, 5.0, 3.5))
	static_blocks.append(Rect2(-11.5, -6.75, 11, 1.0))
	static_blocks.append(Rect2(0.5, -6.75, 11, 1.0))
	for block: Rect2 in DECK_BLOCKS:
		static_blocks.append(block)
		static_blocks.append(Rect2(-block.end.x, block.position.y, block.size.x, block.size.y))
	var parts: Array[Rect2] = []
	for part: Rect2 in PARTITIONS:
		parts.append(snap_bounds(part))
	build_navmesh(Vector2(WALK_BOUNDS.position.x, WALK_BOUNDS.end.x),
		Vector2(WALK_BOUNDS.position.y, WALK_BOUNDS.end.y), static_blocks, parts, STATIONS, PR_BOARDS)
	var glass := partition_bounds(GLASS_PARTITIONS)
	_glass_door = {"wall": glass[0], "jamb": glass[1], "normal": Vector3.RIGHT, "axis": Vector3.BACK}


func is_outdoors(point: Vector3) -> bool:
	return absf(point.x) <= 11.5 and point.z < -6.2 and point.z >= -9.72


func room_at(point: Vector3) -> int:
	if is_outdoors(point):
		return -1
	for i in ROOMS.size():
		if ROOMS[i].has_point(Vector2(point.x, point.z)):
			return i
	return -1


func surface(point: Vector3) -> String:
	var p := Vector2(point.x, point.z)
	for rug: Rect2 in RUGS:
		if rug.has_point(p):
			return "rug"
	# Honed cream limestone flagstones and sun-baked terracotta runner both yield crisp stone footsteps.
	return "travertine"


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
		0: # Sea Terrace — limestone flagstones, lime plaster arches & panoramic sea glazing
			return {"size": 0.24, "damping": 0.68, "wet_scale": 0.64}
		1: # Arch Gallery — vaulted lime plaster arches & exposed honey-cedar pergola beams
			return {"size": 0.22, "damping": 0.72, "wet_scale": 0.60}
		2: # Cliff Study — recessed walnut bookcases, thick plaster niches & woven coastal rugs
			return {"size": 0.15, "damping": 0.88, "wet_scale": 0.48}
	return {"size": 0.28, "damping": 0.64, "wet_scale": 0.68}


func exit_waypoint(start: Vector3, goal: Vector3) -> PackedVector3Array:
	if absf(start.x) <= 1.2 and start.z > 3.0 and absf(goal.x) > 3.5 and goal.z < -1.0:
		return PackedVector3Array([Vector3(0, 0, 0.5)])
	return PackedVector3Array()
