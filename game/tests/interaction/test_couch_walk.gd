extends "res://tests/case.gd"
const Office = preload("res://tests/interaction/test_office_overview.gd")
const Station = preload("res://core/presentation/desk_binder.gd").Station
const CELL := 0.04
const BODY := 0.14
const STEP := 1.0 / 30
## The two salons. Nothing outside them is near a lounge seat.
const SALONS: Array[Rect2] = [Rect2(-19.0, -4.0, 8.5, 8.6), Rect2(11.0, -5.5, 6.0, 7.5)]


func test_pets_walk_round_the_furniture_and_climb_onto_every_couch() -> void:
	for world: StringName in [&"meridian", &"selva", &"costa", &"vinter"]:
		var office := Office.new()
		office._office(world)
		var binder := office.loader.binder
		var map := office._navigation_map()
		var home := binder.seating.location("a")
		binder.prepare_lounge()
		var furniture := _furniture(office.loader.world, binder.stations.slice(12))
		office.session.reduced_motion = false
		for seat in 7:
			var name := "%s couch %d" % [world, seat]
			check(binder.move_lead("a", 13 + seat, map), name + " is taken")
			var couch := binder.stations[12 + seat]
			_walk(couch, furniture, name + " arriving")
			check(binder.move_lead("a", home.y, map), name + " is left")
			_walk(binder.stations[home.y - 1], furniture, name + " leaving")
		office._teardown()
		NavigationServer3D.free_rid(map)


# A second thought never teleports the pet, whatever it was doing.
func test_recalls_and_swaps_carry_on_from_where_each_pet_is() -> void:
	for world: StringName in [&"meridian", &"selva"]:
		var office := Office.new()
		office._office(world)
		var binder := office.loader.binder
		var map := office._navigation_map()
		var home := binder.seating.location("a").y
		binder.prepare_lounge()
		var furniture := _furniture(office.loader.world, binder.stations.slice(12))
		office.session.reduced_motion = false
		# Desk (0) or couch, and how long before the next thought: mid-walk,
		# mid-climb, seated, while the lid shuts and on to another couch.
		var moves := [
			[15, 6.0], [0, 1.0], [15, 30.0], [0, 0.2], [15, 40.0], [0, 1.6], [16, 1.6], [0, 0.6],
			[13, 3.0], [0, 3.0], [13, 60.0], [0, 1.4], [17, 30.0], [0, 1.4], [18, 0.3], [0, 60.0],
		]
		for move: Array in moves:
			var desk: int = move[0] if move[0] else home
			var was := binder.stations[binder.seating.location("a").y - 1].cues.actor.global_position
			check(binder.move_lead("a", desk, map), "%s to %d" % [world, desk])
			var station := binder.stations[desk - 1]
			var actor := station.cues.actor
			if station.trip:
				station.trip.advance(0, false)
			check(actor.global_position.distance_to(was) < 0.15, "%s to %d starts from %s, not %s" % [
				world, desk, was.snappedf(0.01), actor.global_position.snappedf(0.01)])
			var seconds: float = move[1]
			_walk(station, furniture, "%s to %d" % [world, desk], seconds)
		office._teardown()
		NavigationServer3D.free_rid(map)


# Short legs run out long before the cushion, so the feet ride up with the
# body, and a paw holds the edge until a foot is on something.
func test_climbing_pets_stay_in_one_piece_and_holding_on() -> void:
	var office := Office.new()
	office._office(&"meridian")
	var binder := office.loader.binder
	var map := office._navigation_map()
	var home := binder.seating.location("a").y
	binder.prepare_lounge()
	var agents := office.session.mirror.agents.duplicate(true)
	for species: String in ["sheep", "bot", "crab", "penguin", "arch", "pi", "herald"]:
		agents.a.species = species
		office._roster(agents)
		office.session.reduced_motion = false
		var couch := binder.stations[13].desk
		for desk: int in [14, home]:
			check(binder.move_lead("a", desk, map), species + " moves")
			var station := binder.stations[desk - 1]
			var actor := station.cues.actor
			actor.set_process(false)
			var rig := actor.find_child("Skeleton3D", true, false) as Skeleton3D
			var apart := 0.0
			var loose := 0.0
			var climbed := false
			for i in 3600:
				if not station.trip or not station.trip.advance(STEP, false):
					break
				if not station.trip.state().get("couch"):
					continue
				climbed = true
				actor._process(STEP)
				apart = maxf(apart, _apart(actor, rig))
				var u: float = station.trip.state().u
				if u > 0.18 and u < 0.66:
					loose = maxf(loose, _loose(actor, rig, couch))
			station.trip = null
			# A sheep hoof swings 0.27 from its seated rest at a walk; other feet touch the body.
			check(climbed and apart < (0.27 if rig else 0.01), "%s keeps its feet on the way to %d (%.2f)" % [
				species, desk, apart])
			check(loose < 0.11, "%s holds on on the way to %d (%.2f off)" % [species, desk, loose])
		office.session.reduced_motion = true
		binder._process(0.1)
	office._teardown()
	NavigationServer3D.free_rid(map)


func _apart(actor: Node3D, rig: Skeleton3D) -> float:
	var apart := 0.0
	if rig:
		rig.force_update_all_bone_transforms()
		for hoof: int in [rig.find_bone("DEF-foot.L"), rig.find_bone("DEF-foot.R")]:
			apart = maxf(apart, rig.get_bone_global_pose(hoof).origin.distance_to(rig.get_bone_global_rest(hoof).origin))
		return apart
	var body := actor.find_child("Body", true, false) as MeshInstance3D
	var around := body.global_transform * body.get_aabb()
	for id: String in ["Foot-1", "Foot1"]:
		var foot := actor.find_child(id, true, false) as MeshInstance3D
		var box := foot.global_transform * foot.get_aabb()
		var gap := (around.position - box.end).max(box.position - around.end).max(Vector3.ZERO)
		apart = maxf(apart, gap.length())
	return apart


# How far the nearest hoof, flipper or claw is from the floor or the cushion.
func _loose(actor: Node3D, rig: Skeleton3D, couch: Node3D) -> float:
	var tips: Array[Vector3] = []
	if rig:
		for suffix: String in [".L", ".R"]:
			var arm := rig.get_bone_global_pose(rig.find_bone("DEF-arm" + suffix)).origin
			var hand := rig.get_bone_global_pose(rig.find_bone("DEF-hand" + suffix)).origin
			var foot := rig.get_bone_global_pose(rig.find_bone("DEF-foot" + suffix)).origin
			tips.append(rig.global_transform * (hand + arm.direction_to(hand) * 0.08))
			tips.append(rig.global_transform * (foot + Vector3.DOWN * 0.06))
	else:
		for id: String in ["Foot-1", "Foot1", "Hand-1", "Hand1"]:
			var part := actor.find_child(id, true, false) as MeshInstance3D
			var box := part.global_transform * part.get_aabb()
			tips.append(Vector3(box.get_center().x, box.position.y, box.get_center().z))
	var height: float = couch.get("height")
	var loose := INF
	for tip in tips:
		var at := couch.to_local(tip)
		var cushion := Vector3(at.x, height, minf(at.z, 0.33))
		loose = minf(loose, minf(absf(at.y), at.distance_to(cushion)))
	return loose

# Grounded except while climbing onto the couch, never faster than a walk,
# never inside the furniture, and exactly in place at the end.
func _walk(station: Station, furniture: Dictionary, what: String, seconds := 60.0) -> void:
	var actor := station.cues.actor
	if station.trip == null:
		check(false, what + " walks")
		return
	var previous := actor.global_position
	var high := 0.0
	var fastest := 0.0
	var blocked := Vector3.INF
	var frames := 0
	while frames < seconds / STEP and station.trip.advance(STEP, false):
		var at := actor.global_position
		# Desks still have their own hop.
		if _salon(at):
			high = maxf(high, at.y)
			fastest = maxf(fastest, at.distance_to(previous) / STEP)
			if at.y < 0.16 and blocked == Vector3.INF and _hits(furniture, at):
				blocked = at
		previous = at
		frames += 1
	var arrived := frames < seconds / STEP
	check(arrived or seconds < 60, what + " ends")
	check(high < 0.66, what + " never leaps over the furniture (rose to %.2f)" % high)
	check(fastest < 2.0, what + " never slides (%.2f m/s)" % fastest)
	check(blocked == Vector3.INF, what + " keeps clear of the furniture at " + str(blocked.snappedf(0.01)))
	if arrived:
		station.trip = null
		check(actor.transform.is_equal_approx(Transform3D.IDENTITY), what + " settles in place")


func _salon(at: Vector3) -> bool:
	return SALONS.any(func(area: Rect2) -> bool: return area.has_point(Vector2(at.x, at.z)))


func _furniture(world: Node, couches: Array) -> Dictionary:
	var cells := {}
	for mesh: MeshInstance3D in world.find_children("*", "MeshInstance3D", true, false):
		if not mesh.mesh or not mesh.is_visible_in_tree() \
				or couches.any(func(couch: Station) -> bool: return couch.desk.is_ancestor_of(mesh)):
			continue
		var bounds := mesh.global_transform * mesh.get_aabb()
		if bounds.position.y > 0.45 or bounds.end.y < 0.08 or not SALONS.any(func(area: Rect2) -> bool:
				return area.intersects(Rect2(bounds.position.x, bounds.position.z, bounds.size.x, bounds.size.z))):
			continue
		var faces := mesh.mesh.get_faces()
		var frame := mesh.global_transform
		for i in range(0, faces.size(), 3):
			_cover(cells, frame * faces[i], frame * faces[i + 1], frame * faces[i + 2])
	return cells


func _cover(cells: Dictionary, a: Vector3, b: Vector3, c: Vector3) -> void:
	if maxf(a.y, maxf(b.y, c.y)) < 0.08 or minf(a.y, minf(b.y, c.y)) > 0.45:
		return
	var p := Vector2(a.x, a.z)
	var q := Vector2(b.x, b.z)
	var r := Vector2(c.x, c.z)
	var bounds := Rect2(p.min(q).min(r), Vector2.ZERO).expand(p.max(q).max(r))
	for area in SALONS:
		var low := (bounds.position.max(area.position) / CELL).floor()
		var high := (bounds.end.min(area.end) / CELL).floor()
		for x in range(int(low.x), int(high.x) + 1):
			for z in range(int(low.y), int(high.y) + 1):
				if Geometry2D.point_is_inside_triangle((Vector2(x, z) + Vector2.ONE * 0.5) * CELL, p, q, r):
					cells[Vector2i(x, z)] = true


func _hits(cells: Dictionary, at: Vector3) -> bool:
	var center := Vector2(at.x, at.z)
	var reach := int(BODY / CELL) + 1
	var origin := Vector2i((center / CELL).floor())
	for x in range(-reach, reach + 1):
		for z in range(-reach, reach + 1):
			var cell := origin + Vector2i(x, z)
			if cells.has(cell) and ((Vector2(cell) + Vector2.ONE * 0.5) * CELL).distance_to(center) < BODY:
				return true
	return false
