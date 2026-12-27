extends "res://tests/case.gd"

const Floor = preload("res://worlds/vinter/floor.gd")
const Walk = preload("res://core/interaction/walk.gd")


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
