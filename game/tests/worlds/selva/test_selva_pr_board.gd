extends "res://tests/case.gd"

const Bench = preload("res://tests/acceptance/bench.gd")
const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")
const SelvaFloor = preload("res://worlds/selva/floor.gd")

const PLANTS := [
	"ArrivalMonsteraE",
	"ArrivalMonsteraW",
	"BoardOlive",
	"RiverHallOlive",
	"RiverHallMonstera",
	"SalonOlive",
	"SalonMonstera",
	"StudyOlive",
	"StudyMonstera",
	"VerandaMonstera",
]


func _bounds(node: Node3D) -> AABB:
	var result := AABB()
	if node is MeshInstance3D:
		result = node.global_transform * (node as MeshInstance3D).get_aabb()
	for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		var box := part.global_transform * part.get_aabb()
		result = result.merge(box) if result.has_volume() else box
	return result


func test_selva_pr_boards_stand_clear_of_walkways_desks_signs_plants_and_screens() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var prior_reduced := session.reduced_motion
	session.reduced_motion = true

	var loader := Loader.new()
	tree.root.add_child(loader)
	loader.switch_to(&"selva")

	var world := loader.world
	var boards := loader.binder.pr_boards.boards
	check(boards.size() == 3, "Selva mounts all 3 PR boards")

	var walkable := SelvaFloor.new()
	var others: Dictionary[String, AABB] = {}
	for station in loader.binder.stations:
		others[station.slot.name] = _bounds(station.desk)
	for neon in loader.binder.neon_signs:
		others[neon.name] = _bounds(neon)
	for index in range(1, 4):
		var sign_name := "room_sign_%d" % index
		var sign_node := world.get_node(sign_name) as Node3D
		others[sign_name] = _bounds(sign_node)
	for plant_name: String in PLANTS:
		var plant_node := world.get_node(plant_name) as Node3D
		others[plant_name] = _bounds(plant_node)
	var planter_foliage := world.get_node_or_null("PlanterFoliage")
	if planter_foliage:
		for pot in planter_foliage.get_children():
			if pot is Node3D:
				others[pot.name] = _bounds(pot as Node3D)

	for i in boards.size():
		var board := boards[i]
		var bounds := _bounds(board)
		check(is_zero_approx(snappedf(bounds.position.y, 0.001)) and bounds.end.y < 1.8,
			"%s stands on the floor below eye level" % board.name)
		for id in others:
			check(not bounds.grow(-0.05).intersects(others[id]),
				"%s clear of %s" % [board.name, id])
		# The benchmark camera follows straight segments without collision.
		for leg in range(1, Bench.SELVA_TOUR.size()):
			var start := Bench.SELVA_TOUR[leg - 1]
			var end := Bench.SELVA_TOUR[leg]
			var from := Vector3(start.x, Bench.TOUR_EYE, start.y)
			var to := Vector3(end.x, Bench.TOUR_EYE, end.y)
			check(bounds.grow(0.29).intersects_segment(from, to) == null,
				"tour leg %d clears %s" % [leg, board.name])
		var footprint := Rect2(bounds.position.x, bounds.position.z, bounds.size.x, bounds.size.z)
		for polygon in walkable.get_polygon_count():
			var corners := walkable.get_polygon(polygon)
			var cell := Rect2(walkable.vertices[corners[0]].x, walkable.vertices[corners[0]].z, 0, 0)
			for corner in corners:
				cell = cell.expand(Vector2(walkable.vertices[corner].x, walkable.vertices[corner].z))
			check(not cell.intersects(footprint), "Nobody walks into %s" % board.name)
		check(board.find_children("*", "CollisionShape3D", true, false).size() == 1,
			"%s has a solid collision shape" % board.name)

	# Canopy Veranda board sits on the south promenade facing North, completely clear of the
	# central doorway (X in [-12.7, -10.5], Z in [-2.55, +2.55]) and south structural column (Z = 6.2).
	var veranda_bounds := _bounds(boards[1])
	var veranda_footprint := Rect2(veranda_bounds.position.x, veranda_bounds.position.z,
		veranda_bounds.size.x, veranda_bounds.size.z)
	var doorway := Rect2(-12.7, -2.55, 2.2, 5.1)
	check(not veranda_footprint.intersects(doorway),
		"Canopy Veranda PR board sits completely outside the central doorway")
	var veranda_approach := boards[1].to_global(Vector3(0.0, 0.0, 1.65))
	veranda_approach.y = 0.0
	check(walkable.room_at(veranda_approach) == 1,
		"Canopy Veranda PR board approach %s is inside room 1" % veranda_approach)
	check(veranda_bounds.end.z <= 5.9 - 0.5,
		"Canopy Veranda PR board clears the south structural column plinth (max_z=%.3f)" % veranda_bounds.end.z)

	loader.free()
	session.reduced_motion = prior_reduced


func test_canopy_veranda_central_doorway_is_unobstructed() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var prior_reduced := session.reduced_motion
	session.reduced_motion = true

	var view := SubViewport.new()
	view.own_world_3d = true
	tree.root.add_child(view)
	var loader := Loader.new()
	view.add_child(loader)
	loader.switch_to(&"selva")

	var world := loader.world
	var boards := loader.binder.pr_boards.boards
	var veranda_board := boards[1]
	var space := world.get_world_3d().direct_space_state
	var walker := PhysicsShapeQueryParameters3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.29
	capsule.height = 1.75
	walker.shape = capsule

	# Sanity check that the physics world sees the relocated PR board at its new position.
	walker.transform.origin = veranda_board.global_position + Vector3.UP * 0.93
	walker.motion = Vector3.ZERO
	check(not space.intersect_shape(walker).is_empty(), "Physics sees the Canopy Veranda PR board at its relocated spot")

	var map := NavigationServer3D.map_create()
	var region := NavigationServer3D.region_create()
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.region_set_use_async_iterations(region, false)
	NavigationServer3D.region_set_map(region, map)
	NavigationServer3D.region_set_navigation_mesh(region, SelvaFloor.new())
	NavigationServer3D.map_force_update(map)

	# Every room's PR board Ctrl+Shift+P approach point (1.65m in front of the board) must be
	# reachable on the navmesh from the central lobby and clear in physics.
	var lobby := Vector3(0.0, 0.0, 1.5)
	for i in boards.size():
		var board := boards[i]
		var p := board.to_global(Vector3(0.0, 0.0, 1.65))
		var approach := Vector3(p.x, 0.0, p.z)
		var route := NavigationServer3D.map_get_path(map, lobby, approach, true)
		var err := route[-1].distance_to(approach) if not route.is_empty() else INF
		check(not route.is_empty() and err < 0.04,
			"PR board %d approach %s reachable from lobby (err=%.4f)" % [i, approach, err])
		walker.transform.origin = approach + Vector3.UP * 0.93
		walker.motion = Vector3.ZERO
		check(space.intersect_shape(walker).is_empty(),
			"PR board %d approach %s clear of physics obstacles" % [i, approach])

	# Straight unobstructed path through the Canopy Veranda <-> Reading Salon central doorway
	# (screen plane at X = -12.2, open span Z in [-2.55, +2.55], Reading Salon lounge starts at X = -13.0).
	for z: float in [-1.15, 0.0]:
		var start := Vector3(-10.0, 0.0, z)
		var foyer := Vector3(-13.0, 0.0, z)
		var deep := Vector3(-13.5, 0.0, z)

		var path := NavigationServer3D.map_get_path(map, start, foyer, true)
		check(not path.is_empty() and path[0].is_equal_approx(start) and path[-1].distance_to(foyer) < 0.04,
			"Doorway reachable on navmesh from %s to %s" % [start, foyer])
		var walked := 0.0
		for i in path.size():
			check(is_equal_approx(path[i].z, z), "Straight constant-Z doorway waypoint at %s" % path[i])
			walker.transform.origin = path[i] + Vector3.UP * 0.93
			walker.motion = Vector3.ZERO
			check(space.intersect_shape(walker).is_empty(), "Physics capsule clear at %s" % path[i])
			if i + 1 < path.size():
				walked += path[i].distance_to(path[i + 1])
				walker.motion = path[i + 1] - path[i]
				check(space.cast_motion(walker)[0] == 1.0,
					"Physics capsule sweep clear from %s to %s" % [path[i], path[i + 1]])
		check(is_equal_approx(walked, start.distance_to(foyer)),
			"Straight navmesh distance from %s to %s (walked=%.3f, direct=%.3f)" % [start, foyer, walked, start.distance_to(foyer)])

		# Querying all the way to X = -13.5 still travels straight through X = -12.2 without any
		# doorway detour, landing cleanly at the Reading Salon foyer boundary X = -13.0.
		var deep_path := NavigationServer3D.map_get_path(map, start, deep, true)
		var deep_walked := 0.0
		for i in range(1, deep_path.size()):
			deep_walked += deep_path[i - 1].distance_to(deep_path[i])
		check(not deep_path.is_empty() and deep_path[-1].is_equal_approx(foyer)
			and is_equal_approx(deep_walked, start.distance_to(foyer)),
			"Query %s -> %s crosses doorway straight to salon edge %s" % [start, deep, foyer])

	# At Z = -1.15 (the old PR board centerline), physics capsule sweeps cleanly all the way to X = -13.5.
	walker.transform.origin = Vector3(-10.0, 0.93, -1.15)
	walker.motion = Vector3(-3.5, 0.0, 0.0)
	check(space.cast_motion(walker)[0] == 1.0,
		"Physics capsule sweeps completely unobstructed along old PR board centerline (-10.0 to -13.5 at Z=-1.15)")

	NavigationServer3D.free_rid(region)
	NavigationServer3D.free_rid(map)
	view.free()
	session.reduced_motion = prior_reduced
