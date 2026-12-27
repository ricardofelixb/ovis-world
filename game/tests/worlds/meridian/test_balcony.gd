extends "res://tests/case.gd"

const Room := preload("res://worlds/meridian/meridian.tscn")
const Floor := preload("res://worlds/meridian/floor.gd")
const Walk := preload("res://core/interaction/walk.gd")
const INSIDE := Vector3(3, 0, -5.5)
const OUTSIDE := Vector3(3, 0, -10)


func test_only_the_open_bay_connects_the_office_and_sky_garden() -> void:
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	(Engine.get_main_loop() as SceneTree).root.add_child(viewport)
	var room := Room.instantiate() as Node3D
	viewport.add_child(room)
	var walk := Walk.new()
	var body := Node3D.new()
	var camera := Camera3D.new()
	viewport.add_child(body)
	body.add_child(camera)
	camera.make_current()
	viewport.add_child(walk)
	var plan := Floor.new()
	walk.setup(body, camera, plan)
	var map := walk.get_navigation_map()
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.region_set_use_async_iterations(walk.get_rid(), false)
	NavigationServer3D.map_force_update(map)
	var space := room.get_world_3d().direct_space_state
	var walker := PhysicsShapeQueryParameters3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.29
	capsule.height = 1.75
	walker.shape = capsule
	body.position = INSIDE
	for goal: Vector3 in [OUTSIDE, INSIDE]:
		check(walk.go(goal), "Click to walk through the bay toward %s" % goal)
		for tick in 120:
			if not walk.moving:
				break
			walk.step(0.05, Vector2.ZERO)
			await viewport.get_tree().process_frame
			walker.transform.origin = body.position + Vector3.UP * 0.93
			check(space.intersect_shape(walker).is_empty(), "No glass or sill at %s" % body.position)
		check(body.position.distance_to(goal) < 0.04, "Arrive at %s" % goal)
	for stick: Vector2 in [Vector2.UP, Vector2.DOWN]:
		walk.stop()
		for tick in 35:
			walk.step(0.1, stick, true)
		if stick == Vector2.UP:
			check(is_equal_approx(body.position.z, -11), "Sprint stops inside the guard rail")
		else:
			check(body.position.z > -6, "Walk back inside")
	for x: float in [-28, -5, 0, 1.5, 4.5, 5, 10, 15]:
		walk.stop()
		body.position = Vector3(x, 0, -6.5)
		for tick in 25:
			walk.step(0.1, Vector2.UP, true)
		check(body.position.z >= -6.501, "Cannot sprint through adjacent glazing at %s" % x)
		var eye := Vector3(x, 1.65, -6.65)
		check(not space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, eye + Vector3.FORWARD)).is_empty(),
			"Packed glass remains at %s" % x)
	body.position = OUTSIDE
	for point: Vector3 in [Vector3(-4, 0, -8), Vector3(6, 0, -8), Vector3(0, 0, -12),
			Vector3(0, 0, -7), Vector3(-0.4, 0, -9.3), Vector3(5.5, 0, -9)]:
		check(not walk.go(point), "Reject click on furniture, wall or beyond slab: %s" % point)
	viewport.free()
