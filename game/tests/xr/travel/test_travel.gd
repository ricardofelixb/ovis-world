extends "res://tests/case.gd"

const Travel = preload("res://xr/travel/travel.gd")
const Floor = preload("res://worlds/meridian/floor.gd")
const Walk = preload("res://core/interaction/walk.gd")
const Pointer = preload("res://core/interaction/pointer.gd")

var origin := Node3D.new()
var eye := Camera3D.new()
var travel := Travel.new()
var walk := Walk.new()
var pointer := Pointer.new()
var input := Travel.InputFrame.new()
var map: RID


func _setup(at := Vector3.ZERO) -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	root.add_child(origin)
	origin.add_child(eye)
	root.add_child(walk)
	root.add_child(travel)
	origin.position = at
	eye.transform = Transform3D(Basis.from_euler(Vector3(-0.15, 0.1, 0.08)), Vector3(0.23, 1.27, -0.12))
	var plan := Floor.new()
	walk.navigation_mesh = plan
	map = NavigationServer3D.map_create()
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.region_set_use_async_iterations(walk.get_rid(), false)
	walk.set_navigation_map(map)
	NavigationServer3D.map_force_update(map)
	travel.bind_rig(origin, eye)
	travel.bind_floor(walk, plan, pointer)
	input.tracking_valid = true
	input.aim_valid = true
	_aim(at + Vector3(0.15, 1.1, 0), Vector3(0, -0.6, -1))
	_tick()


func _aim(at: Vector3, direction: Vector3) -> void:
	input.aim_pose = Transform3D(Basis.looking_at(direction), at)


func _tick(delta := 1.0 / 90.0) -> void:
	input.origin_pose = origin.global_transform
	travel.advance(delta, input)


func _teardown() -> void:
	travel.free()
	origin.free()
	walk.free()
	NavigationServer3D.free_rid(map)


func test_preview_releases_to_floor_without_moving_or_resizing_the_tracked_eye() -> void:
	_setup()
	var local := eye.transform
	var fov := eye.fov
	input.move_stick.y = 1.0
	_tick()
	check(travel.preview == Travel.Preview.VALID and origin.position == Vector3.ZERO,
		"holding previews a real Meridian aisle without moving")
	var landing: Vector3 = travel.preview_point
	input.move_stick = Vector2.ZERO
	_tick()
	check(Vector2(eye.global_position.x, eye.global_position.z).is_equal_approx(Vector2(landing.x, landing.z))
		and landing.z < -1.0, "the head lands at the indicated point")
	check(eye.transform == local and eye.fov == fov and origin.position.y == 0.0,
		"preserve the local tracking transform, eye height and FOV")
	check(travel.preview == Travel.Preview.HIDDEN, "release clears the preview")
	_teardown()


func test_glass_blocks_preview_and_cancel_or_tracking_loss_never_releases_a_jump() -> void:
	_setup(Vector3(-1, 0, 1))
	var before := origin.transform
	_aim(Vector3(-1, 1.2, 1), Vector3(-1, -0.14, 0))
	input.move_stick.y = 1.0
	_tick()
	check(travel.preview == Travel.Preview.BLOCKED and travel.preview_point.x > -3.5,
		"arc ends on the near side of the Meridian studio glass")
	input.move_stick = Vector2.ZERO
	_tick()
	check(origin.transform == before, "blocked release does not move")
	_aim(Vector3(-1, 1.2, 1), Vector3(0, -0.6, -1))
	input.move_stick.y = 1.0
	_tick()
	check(travel.preview == Travel.Preview.VALID, "clear aisle is valid")
	input.back = true
	_tick()
	input.back = false
	_tick()
	check(travel.preview == Travel.Preview.HIDDEN, "Back consumes a held stick until neutral")
	input.move_stick = Vector2.ZERO
	_tick()
	input.move_stick.y = 1.0
	_tick()
	input.aim_valid = false
	_tick()
	input.aim_valid = true
	_tick()
	check(travel.preview == Travel.Preview.HIDDEN, "reacquiring aim with a held stick cannot rearm")
	input.move_stick = Vector2.ZERO
	_tick()
	check(origin.transform == before, "neither cancellation nor pose loss can relocate")
	_teardown()


func test_snap_turns_once_at_each_angle_about_the_actual_head() -> void:
	_setup()
	var head := eye.global_position
	var local := eye.transform
	input.turn_stick.x = 0.9
	_tick()
	check(is_equal_approx(origin.rotation.y, deg_to_rad(-30)) and eye.global_position.is_equal_approx(head),
		"right snap pivots 30 degrees around the real head")
	input.turn_stick.x = -1.0
	_tick()
	check(is_equal_approx(origin.rotation.y, deg_to_rad(-30)), "crossing directly to the other side is not neutral")
	input.turn_stick = Vector2.ZERO
	_tick()
	travel.snap_degrees = Travel.SnapAngle.DEGREES_45
	input.turn_stick.x = -1.0
	_tick()
	check(is_equal_approx(origin.rotation.y, deg_to_rad(15)) and eye.global_position.is_equal_approx(head)
		and eye.transform == local, "left snap is 45 degrees without changing eye tracking")
	_teardown()
