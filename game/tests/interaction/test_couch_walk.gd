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
