extends "res://tests/case.gd"

const Floor = preload("res://worlds/vinter/floor.gd")
const Walk = preload("res://core/interaction/walk.gd")
const World = preload("res://worlds/vinter/vinter.gd")


func test_lake_door_clears_a_walker_and_both_chairs_look_over_ice() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var view := SubViewport.new()
	view.own_world_3d = true
	tree.root.add_child(view)
	var world := (load("res://worlds/vinter/vinter.tscn") as PackedScene).instantiate() as World
	view.add_child(world)
	var camera := Camera3D.new()
	world.add_child(camera)
	camera.make_current()
	# Sweep the full depth of the shelter, not just the veil vertices.
	var curtain := world.get_node("SnowCurtain") as MeshInstance3D
	var faces := curtain.mesh.get_faces()
	var shelter := AABB(Vector3(-0.26, -0.1, -10.56), Vector3(6.52, 3.6, 4.15))
	for i in range(0, faces.size(), 3):
		var bounds := AABB(faces[i], Vector3.ZERO).expand(faces[i + 1]).expand(faces[i + 2])
		check(not shelter.intersects(bounds), "No curtain under eaves")
	for placement in world.alpine.get_placed_aabbs():
		var box: AABB = placement.aabb
		check(not shelter.intersects(box), "Porch clears alpine scenery")
	var space := world.get_world_3d().direct_space_state
	var walker := PhysicsShapeQueryParameters3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.29
	capsule.height = 1.75
	walker.shape = capsule
	for z: float in [-4.0, -5.6, -7.1, -9.0]:
		camera.position = Vector3(1.12, 1.65, z)
		await tree.process_frame
		await tree.physics_frame
		walker.transform.origin = Vector3(1.12, 0.93, -5.5)
		walker.motion = Vector3(0, 0, -2.5)
		var clear := space.cast_motion(walker)[0] == 1.0
		check(clear == (z == -5.6 or z == -7.1), "Slider and collider respond on either side at %s" % z)
		walker.transform.origin.x = -0.5
		check(space.cast_motion(walker)[0] < 1.0, "Adjacent glass remains solid")
	# At full travel the outer pull must stop east of the west rail and its narrower post.
	camera.position = Vector3(0.75, 1.65, -6.34)
	await tree.process_frame
	await tree.physics_frame
	var pull := space.intersect_ray(PhysicsRayQueryParameters3D.create(
		Vector3(-0.2, 1.12, -6.416), Vector3(0.5, 1.12, -6.416)))
	var rail := space.intersect_ray(PhysicsRayQueryParameters3D.create(
		Vector3(0.5, 0.91, -6.7), Vector3(0, 0.91, -6.7)))
	check(not pull.is_empty() and not rail.is_empty(), "Locate the outer pull and west rail")
	if not pull.is_empty() and not rail.is_empty():
		var pull_edge: Vector3 = pull.position
		var rail_edge: Vector3 = rail.position
		var gap := pull_edge.x - rail_edge.x
		check(gap >= 0.0149, "Pull clears west rail by 15 mm: %.4f m" % gap)
	var door := world.get_node("Cabin/LakeDoor") as MeshInstance3D
	var margin := camera.position.x - capsule.radius - (door.global_transform * door.get_aabb()).end.x
	check(margin >= 0.10, "At least 10 cm between the walker and open leaf: %.4f m" % margin)
	for direction: float in [-1.0, 1.0]:
		walker.transform.origin = Vector3(0.75, 0.93, -6.34 - direction)
		walker.motion = Vector3(0, 0, 2.0 * direction)
		check(space.cast_motion(walker)[0] == 1.0, "West edge of the opening clears the walker both ways")
	# Check underfoot across the slab, rim and deck join, including both edges
	# of the walkable slot. Small seams between boards are not gaps here.
	for x: float in [0.75, 1.125, 1.5]:
		for step in 40:
			var foot := Vector3(x, 0, -5.7 - step * 0.035)
			var ray := PhysicsRayQueryParameters3D.create(foot + Vector3.UP * 0.04, foot + Vector3.DOWN * 0.04)
			check(not space.intersect_ray(ray).is_empty(), "Supported threshold at %s" % foot)
	var seats := world.find_children("outdoor_seat_*", "Node3D", true, false)
	check(seats.size() == 2, "Two upholstered lake seats")
	var plan := Floor.new()
	for seat: Node3D in seats:
		var approach := seat.get_node("Approach") as Marker3D
		var eye := seat.get_node("View") as Marker3D
		check(approach != null and eye != null and seat.global_basis.is_orthonormal(), "Unit seat and markers")
		var p := approach.global_position
		check(plan.is_outdoors(p) and is_zero_approx(p.y) and is_equal_approx(p.z, -8.5)
			and absf(p.x - seat.position.x) < 0.1, "Approach on tested aisle")
		walker.transform.origin = p + Vector3.UP * 0.93
		walker.motion = Vector3.ZERO
		check(space.intersect_shape(walker).is_empty(), "Clear standing room")
		var down := PhysicsRayQueryParameters3D.create(p + Vector3.UP, p + Vector3.DOWN * 0.05)
		check(not space.intersect_ray(down).is_empty(), "Timber underfoot")
		var origin := eye.global_position
		var aim := -eye.global_basis.z
		check(origin.y > 1.1 and origin.y < 1.35 and aim.z < -0.90, "Seated eye faces north")
		var sight := PhysicsRayQueryParameters3D.create(origin, origin + aim * 14.0)
		check(space.intersect_ray(sight).is_empty(), "Sightline clear of porch rails and posts")
	view.free()


func test_walk_to_lake_and_back_only_through_the_door() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var walk := Walk.new()
	var body := Node3D.new()
	var eye := Camera3D.new()
	body.add_child(eye)
	walk.add_child(body)
	tree.root.add_child(walk)
	var map := NavigationServer3D.map_create()
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.region_set_use_async_iterations(walk.get_rid(), false)
	walk.set_navigation_map(map)
	var floor_plan := Floor.new()
	walk.setup(body, eye, floor_plan)
	NavigationServer3D.map_force_update(map)
	var lobby := Vector3(0, 0, 1.5)
	body.position = lobby
	for goal: Vector3 in [Vector3(2.85, 0, -8.5), lobby, Vector3(4.65, 0, -8.5), lobby]:
		check(walk.go(goal), "Click route to %s" % goal)
		var through_door := false
		for i in 600:
			if not walk.moving:
				break
			walk.step(0.05, Vector2.ZERO)
			if absf(body.position.z + 6.2) < 0.06:
				through_door = body.position.x >= 0.74 and body.position.x <= 1.51
		check(through_door and body.position.distance_to(goal) < 0.04, "Walk through north opening to %s" % goal)
	for invalid: Vector3 in [Vector3(-28.6, 0, -9), Vector3(8, 0, -7), Vector3(1, 0, -11),
			Vector3(3.75, 0, -9.5), Vector3(2.85, 0, -7.45), Vector3(0, 0, -6.2)]:
		check(not walk.go(invalid), "Not a destination: %s" % invalid)
	body.position = Vector3(1, 0, -4.5)
	for i in 40:
		walk.step(0.1, Vector2.UP, true)
	check(is_equal_approx(body.position.z, -9.75), "Sprint stops at guard rail")
	var outside := false
	if floor_plan.has_method(&"is_outdoors"):
		var deck: bool = floor_plan.call(&"is_outdoors", eye.global_position)
		var inside: bool = floor_plan.call(&"is_outdoors", lobby)
		var lake: bool = floor_plan.call(&"is_outdoors", Vector3(-10, 0, -8))
		outside = deck and not inside and not lake
	check(outside,
		"Outdoor footprint includes eye height but not cabin or terrain")
	check(floor_plan.surface(body.position) == "oak", "Wooden deck, not the slate runner")
	walk.stop()
	for i in 18:
		walk.step(0.1, Vector2.DOWN, true)
	check(body.position.z > -5.5, "Sprint back indoors")
	for x: float in [-1.0, 1.9, 5.9]:
		walk.stop()
		body.position = Vector3(x, 0, -5.5)
		for i in 24:
			walk.step(0.1, Vector2.UP, true)
		check(body.position.z >= -6.0, "No nearest-point jump through glass at %s" % x)
	walk.free()
	NavigationServer3D.free_rid(map)
