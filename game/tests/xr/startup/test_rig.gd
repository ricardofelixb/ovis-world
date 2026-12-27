extends "res://tests/case.gd"

const Rig = preload("res://xr/rig.gd")


func test_touch_profile() -> void:
	var enabled: bool = ProjectSettings.get_setting("xr/openxr/enabled")
	check(not enabled, "desktop does not start OpenXR")
	var path: String = ProjectSettings.get_setting("xr/openxr/default_action_map")
	var actions := load(path) as OpenXRActionMap
	var touch: OpenXRInteractionProfile = actions.interaction_profiles[0]
	var action_set: OpenXRActionSet = actions.action_sets[0]
	check(touch.interaction_profile_path == "/interaction_profiles/oculus/touch_controller", "Touch")
	var bindings := {}
	for binding: OpenXRIPBinding in touch.bindings:
		bindings[binding.binding_path] = binding.action.resource_name
		check(binding.action in action_set.actions, "active action")
	for side: String in ["left", "right"]:
		var prefix := "/user/hand/%s/input/" % side
		var paths := {"aim/pose":"aim_pose", "squeeze/value":"grip", "trigger/value":"trigger",
			"thumbstick":"stick", "thumbstick/click":"stick_click"}
		paths["x/click" if side == "left" else "a/click"] = "primary"
		paths["y/click" if side == "left" else "b/click"] = "secondary"
		for suffix: String in paths:
			check(str(bindings.get(prefix + suffix)) == str(paths[suffix]), prefix + suffix)


func test_tracking_recenter_and_neutral() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var body := Node3D.new()
	tree.root.add_child(body)
	var flat := Camera3D.new()
	body.add_child(flat)
	var rig := Rig.new()
	body.add_child(rig)
	body.rotation.y = 0.7
	rig.eye.transform = Transform3D(Basis.from_euler(Vector3(-0.3, 1.2, 0)), Vector3(1, 1.56, 2))
	rig.recenter(true)
	check(body.get_child(0) == flat and rig.eye.is_current(), "explicit eye, stable child zero")
	check(rig.eye.global_position.is_equal_approx(body.to_global(Vector3.UP * Rig.SEATED)), "seat")
	check(is_equal_approx(rig.eye.global_rotation.y, body.rotation.y), "align yaw")
	check(is_equal_approx(rig.eye.rotation.x, -0.3), "tracking owns pitch")
	rig.recenter(false)
	check(is_equal_approx(rig.eye.global_position.y, Rig.STANDING), "standing")
	var trackers: Array[XRControllerTracker] = []
	for hand: XRController3D in [rig.left, rig.right]:
		var tracker := XRControllerTracker.new()
		tracker.name = hand.tracker
		trackers.append(tracker)
		XRServer.add_tracker(tracker)
		tracker.set_pose(&"aim", Transform3D.IDENTITY, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	rig.sample(true)
	check(rig.input_active, "neutral tracked hands arm")
	trackers[1].set_input(&"primary", true)
	trackers[0].set_input(&"stick", Vector2.UP)
	rig.sample(true)
	check(rig.right.primary and rig.left.stick == Vector2.UP, "read both hands")
	trackers[1].invalidate_pose(&"aim")
	rig.sample(true)
	check(not rig.input_active and not rig.right.primary and rig.left.stick == Vector2.ZERO, "loss clears both")
	trackers[1].set_pose(&"aim", Transform3D.IDENTITY, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	rig.sample(true)
	check(not rig.input_active, "held actions cannot resume")
	trackers[1].set_input(&"primary", false)
	trackers[0].set_input(&"stick", Vector2.ZERO)
	rig.sample(true)
	check(rig.input_active, "neutral resumes")
	rig.sample(false)
	check(not rig.input_active, "head or focus loss cancels input")
	for tracker in trackers:
		XRServer.remove_tracker(tracker)
	body.free()
