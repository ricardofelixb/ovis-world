extends "res://tests/case.gd"

const Travel = preload("res://xr/travel/travel.gd")
const Floor = preload("res://worlds/meridian/floor.gd")
const Costa = preload("res://worlds/costa/floor.gd")
const FloorPlan = preload("res://worlds/shared/floor_plan.gd")
const Walk = preload("res://core/interaction/walk.gd")
const Pointer = preload("res://core/interaction/pointer.gd")
const Office = preload("res://tests/interaction/test_office_overview.gd")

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


func test_controller_inside_glass_shows_only_a_blocked_marker() -> void:
	_setup(Vector3(-1, 0, 1))
	var outside := Vector3(-1, 1.2, 1)
	var toward := Vector3(-1, -0.14, 0)
	var arc := travel.get_node("TravelVisuals/AimArc") as MeshInstance3D
	var marker := travel.get_node("TravelVisuals/LandingMarker") as MeshInstance3D
	_aim(outside, toward)
	input.move_stick.y = 1.0
	_tick()
	check(travel.preview == Travel.Preview.BLOCKED and arc.visible, "show a normal blocked arc from outside glass")
	var glass := travel.preview_point - Vector3.RIGHT * 0.005
	_aim(glass, Vector3.LEFT)
	_tick()
	check(travel.preview == Travel.Preview.BLOCKED and travel.preview_point.is_equal_approx(glass)
		and marker.visible and not arc.visible, "no empty trail when the controller is inside glass")
	_aim(outside, toward)
	_tick()
	check(arc.visible and arc.mesh.get_surface_count() == 1, "the arc returns when the controller leaves glass")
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


func test_smooth_walk_is_opt_in_stops_on_loss_and_reduced_motion_restores_teleport() -> void:
	_setup()
	var local := eye.transform
	input.move_stick = Vector2(0, 1)
	_tick(1.0)
	check(origin.position == Vector3.ZERO and travel.vignette == 0.0, "default is stationary preview")
	input.move_stick = Vector2.ZERO
	input.back = true
	_tick()
	input.back = false
	travel.smooth_walk = true
	_tick()
	input.move_stick = Vector2(0, 1)
	_tick(1.0)
	check(origin.position.z < -0.01 and origin.position.length() < 0.05 and travel.vignette > 0.0,
		"smooth mode walks on the floor and caps displacement after a long frame")
	var stopped := origin.transform
	input.tracking_valid = false
	_tick()
	input.tracking_valid = true
	_tick()
	check(origin.transform == stopped and travel.vignette == 0.0, "loss clears motion and requires neutral")
	input.reduced_motion = true
	_tick()
	check(travel.preview == Travel.Preview.HIDDEN, "changing motion mode with a held stick cannot arm it")
	input.move_stick = Vector2.ZERO
	_tick()
	input.move_stick.y = 1.0
	_tick()
	check(travel.preview == Travel.Preview.VALID and travel.vignette == 0.0, "reduced motion overrides smooth travel")
	check(eye.transform == local and origin.position.y == 0.0, "walking never adds head motion")
	_teardown()


func test_smooth_walk_cannot_step_through_real_studio_partition_or_live_wall() -> void:
	_setup(Vector3(-2.2, 0, 1))
	eye.rotation = Vector3.ZERO
	travel.smooth_walk = true
	_tick()
	input.move_stick.x = -1.0
	for i in 60:
		_tick(1.0 / 30.0)
	check(eye.global_position.x < -2.2 and eye.global_position.x > -3.25,
		"continuous walking stops at studio glass")
	check(travel.vignette == 0.0, "trying to walk into a wall is not synthetic motion")
	var stopped := origin.transform
	var head := eye.global_position
	pointer.walls.append(AABB(Vector3(head.x - 0.2, 0, head.z - 0.03), Vector3(0.4, 2.0, 0.015)))
	input.move_stick = Vector2(0, 1)
	_tick(1.0 / 30.0)
	check(origin.transform == stopped, "live desktop wall data also blocks a step")
	_teardown()


func test_smooth_walk_stays_on_the_nav_edge_and_can_retreat_diagonally() -> void:
	_setup()
	eye.rotation = Vector3.ZERO
	travel.smooth_walk = true
	for retreat: Vector2 in [Vector2(-0.9, -0.4), Vector2(0.7, -0.7), Vector2(0.95, -0.3)]:
		origin.position = Vector3.ZERO
		input.move_stick = Vector2.ZERO
		_tick()
		input.move_stick = Vector2(0.0, 1.0)
		for i in 220:
			_tick()
		var edge := eye.global_position
		var feet := Vector3(edge.x, 0.0, edge.z)
		var snapped := NavigationServer3D.map_get_closest_point(map, feet)
		check(snapped.is_equal_approx(feet) and is_equal_approx(edge.z, -2.75),
			"stop on the Meridian navigation edge, got %s (nearest %s)" % [feet, snapped])
		check(is_zero_approx(travel.vignette), "do not vignette when a step clamps to the current point")
		input.move_stick = retreat
		for i in 24:
			_tick()
		var moved := eye.global_position - edge
		check(moved.x * signf(retreat.x) > 0.2 and moved.z > 0.08,
			"retreat at %s from the edge, moved %s" % [retreat, moved])
	_teardown()


func test_shortcut_uses_the_live_destination_only_after_opaque_cover() -> void:
	_setup()
	var points: Array[Vector3] = [Vector3(0, 0, -1)]
	var calls: Array[int] = [0]
	var resolve := func() -> Travel.Destination:
		calls[0] += 1
		var point := points[0]
		return Travel.Destination.new(point, point + Vector3.RIGHT * 2)
	var local := eye.transform
	input.move_stick.y = 1.0
	_tick()
	check(travel.request_relocation(resolve) and not travel.request_relocation(resolve),
		"canonical action preempts a teleport preview and excludes any second request")
	_tick(1.0)
	check(travel.cover == 1.0 and calls[0] == 0 and origin.position == Vector3.ZERO
		and travel.preview == Travel.Preview.HIDDEN, "even a stalled frame only closes the cover")
	points[0] = Vector3(1, 0, -1)
	_tick(1.0)
	check(calls[0] == 1 and travel.cover == 1.0, "re-resolve the moved seat under opaque cover once")
	check(_head_at(Vector3(1, 0, -1)) and (-eye.global_basis.z).dot(Vector3.RIGHT) > 0.95
		and eye.transform == local, "land facing the new target without changing the tracked pose")
	_tick()
	_tick()
	check(travel.cover == 0.0 and not travel.relocating and calls[0] == 1
		and travel.preview == Travel.Preview.HIDDEN, "reveal at destination and keep held stick disarmed")
	_teardown()


func test_cover_cancels_before_commit_and_rejects_a_disappearing_target() -> void:
	_setup()
	var calls: Array[int] = [0]
	var resolve := func() -> Travel.Destination:
		calls[0] += 1
		return null
	var results: Array[bool] = []
	travel.relocation_finished.connect(func(applied: bool) -> void: results.append(applied))
	check(travel.request_relocation(resolve), "queue lift or shortcut")
	_tick()
	input.back = true
	_tick()
	input.back = false
	check(travel.cover == 0.0 and calls[0] == 0, "Back at full cover aborts before the resolver")
	check(travel.request_relocation(resolve), "new request after Back")
	_tick()
	input.tracking_valid = false
	_tick()
	input.tracking_valid = true
	check(calls[0] == 0 and not travel.relocating, "tracking loss also aborts before the resolver")
	check(travel.request_relocation(resolve), "new request on reconnect")
	for i in 4:
		_tick()
	check(calls[0] == 1 and origin.position == Vector3.ZERO and results == [false, false, false],
		"stale selection is not a destination and every request completes once")
	_teardown()


func test_return_keeps_last_valid_anchor_and_refuses_an_anchor_that_becomes_blocked() -> void:
	_setup()
	var anchor := eye.global_position
	eye.position.x = -3.25
	_tick()
	check(travel.request_return(), "queue return after a physical step into glass")
	for i in 3:
		_tick()
	check(_head_at(anchor) and eye.position.x == -3.25, "return to last valid spot without recentering the real eye")
	eye.position.z = -9.0
	_tick()
	var before := origin.transform
	pointer.walls.append(AABB(anchor - Vector3(0.2, 2, 0.2), Vector3(0.4, 3.0, 0.4)))
	travel.request_return()
	for i in 3:
		_tick()
	check(origin.transform == before and travel.cover == 0.0, "no nearest-room fallback when the anchor is blocked")
	_teardown()


func test_floor_round_trip_commits_once_each_way_and_preserves_room_offset() -> void:
	_setup()
	var local := eye.transform
	var commits: Array[int] = [0]
	var floor_arrival := Vector3(0, 0, 4.5)
	var upper_arrival := floor_arrival + Vector3.UP * 3.0
	var bind_arrival := func(plan: FloorPlan, arrival: Vector3) -> Travel.Destination:
		commits[0] += 1
		walk.position.y = arrival.y
		walk.navigation_mesh = plan
		walk.force_update_transform()
		NavigationServer3D.map_force_update(map)
		travel.bind_floor(walk, plan, pointer)
		return Travel.Destination.new(arrival, Vector3.ZERO, arrival)
	check(travel.request_relocation(bind_arrival.bind(Costa.new(), upper_arrival)), "stage outbound floor")
	_tick()
	check(commits[0] == 0, "floor cannot change before cover")
	_tick()
	check(commits[0] == 1 and _head_at(upper_arrival) and origin.position.y == upper_arrival.y
		and travel.cover == 1.0, "arrive at the new floor elevation behind cover")
	_tick()
	check(travel.request_relocation(bind_arrival.bind(Floor.new(), floor_arrival)), "stage inbound floor")
	for i in 4:
		_tick()
	check(commits[0] == 2 and _head_at(floor_arrival) and eye.transform == local
		and origin.position.y == 0.0, "return floor once with the same room offset and tracking height")
	_teardown()


func test_stereo_feedback_distinguishes_landings_and_clears_after_loss() -> void:
	_setup()
	var arc := travel.get_node_or_null("TravelVisuals/AimArc") as MeshInstance3D
	var marker := travel.get_node_or_null("TravelVisuals/LandingMarker") as MeshInstance3D
	var overlay := travel.get_node_or_null("TravelVisuals/ComfortOverlay") as MeshInstance3D
	if not arc or not marker or not overlay:
		check(false, "travel binds its own 3D feedback meshes, not a CanvasLayer")
		_teardown()
		return
	input.move_stick.y = 1.0
	_tick()
	var ring := marker.mesh
	check(marker.visible and arc.visible and arc.mesh.get_surface_count() > 0 and not overlay.visible,
		"world-space arc and ring alone are visible on valid aim")
	_aim(Vector3(-1, 1.2, 1), Vector3(-1, -0.14, 0))
	_tick()
	check(marker.visible and marker.mesh != ring, "blocked feedback is a different mesh, not only a new color")
	input.tracking_valid = false
	_tick()
	check(not marker.visible and not arc.visible and not overlay.visible, "tracking loss hides all feedback")
	input.tracking_valid = true
	input.move_stick = Vector2.ZERO
	travel.smooth_walk = true
	_tick()
	input.move_stick.y = 1.0
	_tick()
	var material := overlay.material_override as ShaderMaterial
	var vignette_strength: float = material.get_shader_parameter("vignette")
	check(overlay.visible and vignette_strength > 0.0, "real synthetic motion feeds the stereo vignette")
	check(travel.request_relocation(func() -> Travel.Destination: return null), "queue opaque relocation")
	_tick()
	var opacity: float = material.get_shader_parameter("cover")
	check(overlay.visible and opacity == 1.0, "opaque cover replaces the vignette")
	travel.cancel_input()
	check(not overlay.visible, "external cancel hides the overlay without waiting for another pose")
	_teardown()


func test_real_desk_target_is_reused_but_never_activated_by_travel() -> void:
	_setup()
	var office := Office.new()
	office._office()
	var desk_map := office._navigation_map()
	var desktop := office.controls
	travel.bind_floor(desktop.walk, desktop.walk.floor_plan, desktop.pointer)
	var target := desktop._people["a"]
	var approach := desktop._target_approach(target)
	origin.position = approach + target.desk.global_basis.z * 0.7
	var from := origin.position + Vector3.UP * 1.2
	_aim(from, from.direction_to(target.bounds.get_center()))
	_tick()
	input.move_stick.y = 1.0
	_tick()
	check(travel.preview == Travel.Preview.VALID and travel.preview_point == approach,
		"aiming at the existing desktop target shows its approach, not its center")
	input.move_stick = Vector2.ZERO
	_tick()
	check(_head_at(approach) and office.session.focused_agent_key.is_empty() and not desktop.walk.seated,
		"release reaches the desk without focusing a seat or terminal")
	var before := origin.transform
	var middle := from.lerp(target.bounds.get_center(), 0.4)
	desktop.pointer.walls.append(AABB(middle - Vector3(0.2, 1.0, 0.1), Vector3(0.4, 2.0, 0.2)))
	input.move_stick.y = 1.0
	_tick()
	check(travel.preview == Travel.Preview.BLOCKED, "the same desk is blocked behind a live interaction wall")
	input.move_stick = Vector2.ZERO
	_tick()
	check(origin.transform == before, "occluded desk release does not move")
	office._teardown()
	NavigationServer3D.free_rid(desk_map)
	_teardown()


func test_startup_overflow_laptop_previews_and_lands_with_a_stale_cached_approach() -> void:
	_setup()
	var office := Office.new()
	var extra := {}
	for i in 17:
		var key := "extra%02d" % i
		extra[key] = {"key":key, "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":key, "terminalId":key, "agentKind":"pi", "freshness":"live", "attention":"working"}
	office._office(&"meridian", extra)
	var desk_map := office._navigation_map()
	var desktop := office.controls
	travel.bind_floor(desktop.walk, desktop.walk.floor_plan, desktop.pointer)
	var target := desktop._people["extra12"]
	var cached := target.approach
	var from := Vector3(-13.1, 1.3, 2.95)
	origin.position = from * Vector3(1, 0, 1) - eye.position * Vector3(1, 0, 1)
	_aim(from, from.direction_to(target.bounds.get_center()))
	_tick()
	input.move_stick.y = 1.0
	_tick()
	var preview := travel.preview
	var landing := travel.preview_point
	input.move_stick = Vector2.ZERO
	_tick()
	check(target.approach == cached, "XR leaves the desktop cache alone")
	var canonical := desktop._target_approach(target)
	check(cached.distance_to(canonical) > 0.015, "startup approach really predates navigation sync")
	check(preview == Travel.Preview.VALID and landing.is_equal_approx(canonical),
		"the startup laptop previews the live desktop approach, got %s at %s instead of %s" % [preview, landing, canonical])
	check(_head_at(canonical) and office.session.focused_agent_key.is_empty(), "release lands without activating the laptop")
	office._teardown()
	NavigationServer3D.free_rid(desk_map)
	_teardown()


func test_landing_on_a_disconnected_navigation_island_is_blocked() -> void:
	_setup()
	var islands := FloorPlan.new()
	islands.build_navmesh(Vector2(-2, 2), Vector2(-6, 2), [Rect2(-2, -2, 4, 0.75)], [], [], [])
	walk.navigation_mesh = islands
	NavigationServer3D.map_force_update(map)
	travel.bind_floor(walk, islands, pointer)
	_aim(Vector3(0, 1.1, 0), Vector3(0, -0.15, -1))
	_tick()
	input.move_stick.y = 1.0
	_tick()
	var point := travel.preview_point
	check(point.z < -2.0 and NavigationServer3D.map_get_closest_point(map, point).is_equal_approx(point)
		and travel.preview == Travel.Preview.BLOCKED, "floor hit alone is not a connected route")
	input.move_stick = Vector2.ZERO
	_tick()
	check(origin.position == Vector3.ZERO, "an unreachable island cannot accept a release")
	_teardown()


func test_release_revalidates_aim_pose_and_landing() -> void:
	_setup()
	input.move_stick.y = 1.0
	_tick()
	check(travel.preview == Travel.Preview.VALID, "start with a visible valid preview")
	_aim(Vector3(0.75, 1.1, 0), Vector3(0, -0.6, -1))
	input.move_stick = Vector2.ZERO
	_tick()
	check(origin.position == Vector3.ZERO, "a pose jump on release cannot land at an unpreviewed point")
	input.move_stick.y = 1.0
	_tick()
	check(travel.preview == Travel.Preview.VALID, "next gesture previews at the updated aim")
	var landing := travel.preview_point
	pointer.walls.append(AABB(landing - Vector3(0.2, 0, 0.2), Vector3(0.4, 2.0, 0.4)))
	input.move_stick = Vector2.ZERO
	_tick()
	check(origin.position == Vector3.ZERO, "a landing blocked since preview cannot release")
	input.move_stick.y = 1.0
	input.aim_pose.basis.z = Vector3(NAN, 0, 0)
	_tick()
	check(travel.preview == Travel.Preview.HIDDEN, "nonfinite aim clears movement without rendering it")
	_teardown()


func _head_at(point: Vector3) -> bool:
	return Vector2(eye.global_position.x, eye.global_position.z).is_equal_approx(Vector2(point.x, point.z))
