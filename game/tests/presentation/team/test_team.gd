extends "res://tests/case.gd"

const Team = preload("res://core/presentation/desk_team.gd")
const DESK = preload("res://worlds/meridian/desk/hero_desk.tscn")
const SessionState = preload("res://core/session.gd")
const LEAD := {"key":"lead", "label":"Finch", "attention":"working"}


func test_badge_reaches_every_helper_without_paging_the_selection_away() -> void:
	var desk := DESK.instantiate() as Node3D
	var team := Team.new()
	desk.add_child(team)
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var members: Array[Dictionary] = []
	for i in 8:
		members.append({"key":str(i), "species":"bot"})
	team.apply(41, 3, LEAD, members, "", false, false)
	check(team.targets().keys() == ["0", "1", "2", "+N"], "three helpers and the badge")
	team.cycle()
	team.apply(41, 3, LEAD, members, "", false, false)
	check(team.targets().keys() == ["3", "4", "5", "+N"], "refresh preserves the page")
	team.cycle()
	check(team.targets().keys() == ["6", "7", "+N"], "last page has no phantom helper")
	team.cycle()
	check(team.targets().has("0"), "wrap to first page")
	team.apply(41, 3, LEAD, members, "7", false, false)
	var seen := {}
	for page in 4:
		var shown := team.targets()
		check(shown.has_all(["7", "+N"]) and shown.size() <= 4, "keep selection in three places")
		for key: String in shown:
			var target := shown[key] as Node3D
			check(target.is_visible_in_tree() and team.is_ancestor_of(target), "live gaze target " + key)
			seen[key] = true
		team.cycle()
	check(seen.size() == 9, "pinned selection cannot strand another helper")
	members.resize(3)
	team.apply(41, 3, LEAD, members, "7", false, false)
	team.cycle()
	check(team.targets().keys() == ["0", "1", "2"], "no overflow after shrink")
	team.apply(41, 3, {}, members, "", false, false)
	check(team.targets().is_empty(), "vacancy removes old targets")
	desk.free()


func test_identity_and_pose_follow_the_mirror_without_rebuilding_on_refresh() -> void:
	var desk := DESK.instantiate() as Node3D
	var team := Team.new()
	desk.add_child(team)
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var members: Array[Dictionary] = [{"key":"one", "species":"crab", "attention":"working"}]
	team.apply(41, 3, LEAD, members, "", false, false)
	var one := team.targets()["one"]
	check(one.is_processing(), "live typing")
	check(one.has_node("Laptop"), "each helper brings its own laptop")
	if one.has_node("Hand1"):
		var hand := one.get_node("Hand1") as Node3D
		var low := hand.global_position.y
		members[0].needsYou = true
		team.apply(41, 3, LEAD, members, "one", false, true)
		check(team.targets()["one"] == one and not one.is_processing(), "static selected pose")
		check(hand.global_position.y > low + .06, "pending prompt raises a claw even while working")
		members[0].freshness = "away"
		team.apply(41, 3, LEAD, members, "", false, false)
		check(not one.is_processing() and hand.global_position.y < low + .02, "away lowers the claw")
		members[0].freshness = "live"
		team.apply(41, 3, LEAD, members, "", true, false)
		check(not one.is_processing() and hand.global_position.y < low + .02, "reconnecting rests too")
	else:
		check(false, "helper has a posing hand")
	members[0].species = "sheep"
	team.apply(41, 3, LEAD, members, "", false, false)
	check(not is_instance_valid(one), "species replacement retires the old gaze target")
	members[0].key = "two"
	team.apply(42, 1, {"key":"other"}, members, "", false, false)
	check(team.targets().keys() == ["two"], "no old key on a new floor")
	check(team.find_children("*", "SubViewport", true, false).is_empty(), "no extra viewport")
	desk.free()


func test_working_helpers_read_their_laptops_in_reduced_motion() -> void:
	var team := Team.new()
	for species: StringName in [&"sheep", &"bot", &"pi", &"crab", &"penguin", &"arch", &"herald"]:
		team.apply(41, 3, LEAD, [{"key":"one", "species":species, "attention":"working"}], "", false, true)
		var helper := team.targets()["one"] as Team.Miniature
		check(helper.species == species, "%s keeps its own miniature" % species)
		var head := helper.get_node("Head") as Node3D
		var eyes := head.get_node("Eyes") as Node3D
		var mouth := head.get_node("Mouth") as Node3D
		check(head.rotation.x > .4 and eyes.position.y < 0, "%s looks down at the laptop" % species)
		check(head.position.z > Team.Miniature.SEAT.z + .05, "%s tips its head from the neck" % species)
		check(eyes.scale.y > .45 and eyes.scale.y < .8, "%s attentive eyes" % species)
		if species != &"penguin":
			var smile := head.get_node_or_null("Smile") as Node3D
			check(smile and smile.visible and smile.scale.y < .8, "%s restrained smile" % species)
		helper.pose({"attention":"working", "needsYou":true}, false, false, true)
		check(head.rotation.x < 0 and eyes.scale.y == 1 and mouth.visible and mouth.scale.y == 1, "Look up for input")
	team.free()


func test_quiet_syllables_taper_into_the_helper_smile() -> void:
	for species: StringName in [&"sheep", &"bot", &"pi", &"crab", &"arch", &"herald"]:
		var helper := Team.Miniature.new(species, "one")
		var mouth := helper.get_node("Head/Mouth") as MeshInstance3D
		for attention: String in ["working", "idle"]:
			helper.pose({"attention":attention}, false, false, true)
			helper.set_speaking(.125)
			var jaw := mouth.mesh
			var mid_height := mouth.scale.y
			var smile := helper.get_node_or_null("Head/Smile") as MeshInstance3D
			# Only Codex fades its smile into a meter. Lips curl into the smile.
			var meter := species == &"bot"
			if meter:
				check(smile and smile.visible and mouth.visible and smile.scale.x > .2 and smile.scale.x < .8,
					"%s overlaps smile and jaw during the transition" % species)
			var mid_curl := 0.0 if meter else mouth.get_blend_shape_value(0) * mid_height
			helper.set_speaking(.001)
			check(smile and mouth.scale.y < mid_height, "%s closes before silence" % species)
			if meter:
				check(smile.visible and smile.scale.x > .99, "%s restores the smile before silence" % species)
			else:
				var curl := mouth.get_blend_shape_value(0) * mouth.scale.y
				check(mid_curl > .5 and mid_curl < curl and curl > .99, "%s curls into a full smile" % species)
			var quiet_height := mouth.scale.y
			helper.set_speaking(0)
			check(mouth.mesh == jaw and not mouth.visible and absf(mouth.scale.y - quiet_height) < .01,
				"%s %s has no mesh swap or height jump at zero" % [species, attention])
		helper.free()


func test_speaking_helpers_retain_vowels_across_refresh_and_restore_the_latest_pose() -> void:
	for species: StringName in [&"sheep", &"bot", &"pi", &"crab", &"penguin", &"arch", &"herald"]:
		var helper := Team.Miniature.new(species, "one")
		var mouth := helper.get_node("Head/Mouth") as MeshInstance3D
		helper.pose({"attention":"working"}, false, false, true)
		var work := mouth.transform
		var mesh := mouth.mesh
		helper.set_speaking(.7, -.7)
		var rounded := mouth.scale
		var angle := mouth.rotation.x
		helper.set_speaking(.7, .7)
		check(mouth.scale.x > rounded.x, "%s spreads" % species)
		if species == &"penguin":
			check(angle > mouth.rotation.x and mouth.rotation.x > 0, "articulated beak")
		else:
			check(mouth.visible and mouth.scale.y < rounded.y and mouth.mesh == mesh, "%s opens" % species)
		var speaking := mouth.transform
		helper.pose({"attention":"working"}, true, false, false)
		check(mouth.transform.is_equal_approx(speaking), "a desk refresh does not close the mouth")
		helper.set_speaking(0)
		check(mouth.mesh == mesh and mouth.transform.is_equal_approx(work), "%s returns to work" % species)
		helper.set_speaking(.5)
		helper.pose({"attention":"idle"}, false, false, false)
		helper.set_speaking(0)
		var smile := helper.get_node_or_null("Head/Smile") as Node3D
		var idle := mouth if species == &"penguin" else smile
		check(idle and idle.visible and idle.scale.is_equal_approx(Vector3.ONE) and is_zero_approx(idle.rotation.x), "now idle")
		helper.free()


func test_speech_never_draws_two_mouths_at_once() -> void:
	# Codex keeps its level meter. The penguin has a beak and no smile.
	for species: StringName in [&"sheep", &"pi", &"crab", &"arch", &"herald"]:
		var helper := Team.Miniature.new(species, "one")
		helper.pose({"attention":"idle"}, false, false, false)
		var smile := helper.get_node("Head/Smile") as Node3D
		var mouth := helper.get_node("Head/Mouth") as Node3D
		for step in 21:
			helper.set_speaking(step / 20.0)
			check(smile.visible != mouth.visible, "%s shows one mouth at %d%%" % [species, step * 5])
		helper.free()


func test_preconfigured_desk_stays_still_on_arrival() -> void:
	var desk := DESK.instantiate() as Node3D
	var team := Team.new()
	desk.add_child(team)
	var members: Array[Dictionary] = [
		{"key":"done", "species":"herald", "attention":"done"},
		{"key":"rest", "species":"penguin", "attention":"idle"},
	]
	team.apply(41, 2, LEAD, members, "", false, true)
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var done := team.targets()["done"]
	var rest := team.targets()["rest"]
	check(not done.is_processing() and not rest.is_processing(), "mount respects reduced motion")
	for side: String in ["Hand-1", "Hand1"]:
		var high := done.get_node(side) as Node3D
		var low := rest.get_node(side) as Node3D
		check(high.global_position.y > low.global_position.y + .06, "static cheer lifts both arms")
	team.apply(41, 2, LEAD, members, "", false, false)
	check(done.is_processing() and rest.is_processing(), "motion can resume in place")
	desk.free()


func test_lead_signal_and_inscription_belong_to_one_desk_at_all_distances() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var desks: Array[Node3D] = []
	var signals: Array[StandardMaterial3D] = []
	for i in 2:
		var desk := DESK.instantiate() as Node3D
		desks.append(desk)
		var team := Team.new()
		desk.add_child(team)
		root.add_child(desk)
		var lead := LEAD.duplicate()
		lead.needsYou = true
		team.apply(41, 3, lead, [], "", false, true)
		var inscription := desk.get_node("nameplate/Inscription") as Label3D
		var status := desk.get_node("nameplate/Status") as Label3D
		check(inscription.text == "Finch" and "41" in status.text and "03" in status.text, "address and name")
		check("NEED YOU" in status.text, "pending input is legible without motion or color")
		if i == 1:
			team.apply(41, 3, lead, [], "", true, false)
			check("NEED YOU" not in status.text and inscription.modulate.a < 1.0, "no stale call")
			team.apply(42, 4, {}, [], "", false, false)
			check(inscription.text == "Vacant" and "04" in status.text, "clear the previous occupant")
		for plate: MeshInstance3D in desk.find_children("SM_Plate*", "MeshInstance3D", true, false):
			var lamp := plate.get_active_material(4) as StandardMaterial3D
			if i == 0:
				signals.append(lamp)
			else:
				check(lamp.emission_energy_multiplier == 0, "vacant lens off")
	for lamp in signals:
		check(lamp.emission_energy_multiplier > 0, "another desk going dark does not clear this signal")
	for desk in desks:
		desk.free()


func _check_draw_distance(team: Team, distance: float, label: String) -> void:
	var targets := team.targets()
	check(targets.has("+N"), label + ": badge shown")
	for key: String in targets:
		var target := targets[key] as Node3D
		var meshes := target.find_children("*", "GeometryInstance3D", true, false)
		check(not meshes.is_empty(), label + ": meshes on " + key)
		if target is GeometryInstance3D:
			meshes.append(target)
		for mesh: GeometryInstance3D in meshes:
			check(is_equal_approx(mesh.visibility_range_end, distance), "%s: %s/%s draws to %s m" % [label, key, mesh.name, distance])


func test_ultra_extends_helper_draw_distance_and_high_restores_it() -> void:
	var session := (Engine.get_main_loop() as SceneTree).root.get_node("/root/Session") as SessionState
	var graphics := session.graphics
	var prev_preset := graphics.preset
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	graphics.select("high")
	graphics.apply(view, null)
	var desk := DESK.instantiate() as Node3D
	var team := Team.new()
	desk.add_child(team)
	view.add_child(desk)
	var members: Array[Dictionary] = []
	for i in 8:
		members.append({"key":str(i), "species":"bot"})
	team.apply(41, 3, LEAD, members, "", false, false)
	_check_draw_distance(team, Team.Miniature.DRAW_DISTANCE, "High")
	graphics.select("ultra")
	graphics.apply(view, null)
	_check_draw_distance(team, Team.Miniature.ULTRA_DRAW_DISTANCE, "Ultra existing helpers")
	check(is_equal_approx(Team.Miniature.ULTRA_DRAW_DISTANCE, 28.0), "Ultra helpers draw to 28 m")
	team.cycle()
	check(team.targets().keys() == ["3", "4", "5", "+N"], "next page spawns new helpers")
	_check_draw_distance(team, Team.Miniature.ULTRA_DRAW_DISTANCE, "Ultra new helpers")
	graphics.select("high")
	graphics.apply(view, null)
	_check_draw_distance(team, Team.Miniature.DRAW_DISTANCE, "Back to High")
	graphics.select(prev_preset)
	view.free()


func test_helpers_and_cast_track_gaze_pause_to_listen_and_nod_on_send() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var helper := Team.Miniature.new(&"bot", "h")
	root.add_child(helper)
	var head := helper.get_node("Head") as Node3D
	var eyes := head.get_node("Eyes") as Node3D
	helper.pose({"attention":"idle"}, false, false, false)
	helper.set_attention(Vector3(1.5, 0.4, 2.0), 1.8)
	helper._process(0.3)
	check(head.rotation.y > 0.25, "idle nearby helper turns toward player")
	helper.pose({"attention":"working"}, false, false, false)
	var hand := helper.get_node("Hand1") as Node3D
	var before_work_z := hand.position.z
	helper._process(0.016)
	var first_frame_z := hand.position.z
	helper._process(0.5)
	check(first_frame_z > before_work_z and first_frame_z < hand.position.z - 0.02,
		"helper hands ease into typing instead of teleporting in one frame")
	check(head.rotation.x > 0.35, "working helper returns to laptop")
	var before_tilt := head.rotation.z
	helper.set_listening(true)
	check(absf(head.rotation.z - before_tilt) < 0.001, "helper tilt eases in instead of snapping on V press")
	helper._process(0.4)
	check(head.rotation.y > 0.25 and head.rotation.x < 0.2 and eyes.scale.y <= 0.86 and eyes.scale.y > 0.7 and head.rotation.z > 0.03,
		"listening pauses laptop gaze with calm eyes and subtle tilt")
	helper.set_listening(false)
	helper.acknowledge_send()
	var before_nod := head.rotation.x
	helper._process(0.18)
	check(head.rotation.x > before_nod + 0.08, "helper nods on send")
	for i in 10:
		helper._process(0.08)
	helper.set_speaking(0.6, 0.2)
	helper._process(0.4)
	check(head.rotation.y > 0.25, "speaking helper turns toward player")
	helper.set_speaking(0.0)
	helper.pose({"attention":"done"}, false, false, false)
	var joy_mesh := (eyes as MeshInstance3D).mesh
	helper.set_listening(true)
	var calm_mesh := (eyes as MeshInstance3D).mesh
	check(calm_mesh != joy_mesh, "listening swaps done helper from Joy to calm eyes")
	helper.pose({"attention":"done"}, true, false, false)
	check((eyes as MeshInstance3D).mesh == calm_mesh, "calm eyes survive refresh while listening")
	helper.set_listening(false)
	check((eyes as MeshInstance3D).mesh == joy_mesh, "Joy eyes return after listening ends")
	helper.free()

	var cast := preload("res://characters/cast/cast.tscn").instantiate() as Node3D
	root.add_child(cast)
	cast.call("set_species", &"bot")
	cast.call("set_mood", &"happy")
	cast.call("set_reduced_motion", true)
	cast.call("set_listening", true)
	var cast_head := cast.get_node("Head") as Node3D
	var cast_eyes := cast_head.get_node("Eyes") as Node3D
	var cast_joy := cast_head.get_node("Joy") as Node3D
	check(cast_eyes.visible and not cast_joy.visible, "listening shows calm eyes even while celebrating")
	cast.call("set_listening", false)
	cast.call("set_reduced_motion", false)
	cast.call("set_mood", &"stab")
	cast.call("set_typing", 1.0)
	cast.call("set_attention", Vector3(1.2, 0.7, 2.0))
	cast._process(0.4)
	var work_pitch := cast_head.rotation.x
	# Leave out the reading tilt, which eases back as the head comes up.
	var lean := func() -> float:
		return cast_head.position.z - Team.Miniature.Cast.neck_shift(cast_head.rotation.x, cast_head.rotation.y).z
	var before_cast_lean: float = lean.call()
	cast.call("set_listening", true)
	cast._process(0.016)
	var mid_cast_lean: float = lean.call()
	cast._process(0.4)
	var full_cast_lean: float = lean.call()
	check(mid_cast_lean > before_cast_lean and mid_cast_lean < full_cast_lean - 0.005,
		"cast forward lean eases instead of snapping in one frame")
	check(cast_head.rotation.y > 0.25 and cast_head.rotation.x < work_pitch - 0.15 and cast_eyes.scale.y <= 0.86 and cast_head.rotation.z > 0.03,
		"working cast lifts head with calm eyes and subtle tilt while listening")
	cast.call("set_listening", false)
	cast.call("acknowledge_send")
	var cast_before_nod := cast_head.rotation.x
	cast._process(0.18)
	check(cast_head.rotation.x > cast_before_nod + 0.08, "cast nods on send")
	cast.free()


func test_preparing_bridges_nod_to_typing_on_cast_and_helpers() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var cast := preload("res://characters/cast/cast.tscn").instantiate() as Node3D
	root.add_child(cast)
	cast.call("set_species", &"bot")
	cast.call("set_mood", &"content")
	cast.call("set_attention", Vector3(1.2, 0.7, 2.0))
	cast._process(0.4)
	var cast_head := cast.get_node("Head") as Node3D
	var cast_hand := cast.get_node("Hand1") as Node3D
	var idle_hand_z := cast_hand.position.z
	cast.call("set_listening", true)
	cast._process(0.2)
	cast.call("set_listening", false)
	cast.call("acknowledge_send")
	cast.call("set_preparing", 4.0)
	cast._process(0.18)
	check(cast_head.rotation.y > 0.2, "cast keeps facing speaker during nod")
	for i in 12:
		cast._process(0.08)
	check(cast_hand.position.z > idle_hand_z + 0.08 and cast_head.rotation.x > 0.25 and cast_head.rotation.y < 0.15,
		"cast turns to monitor and brings hands onto keyboard after nod while preparing")
	var poised_z := cast_hand.position.z
	cast.call("set_mood", &"stab")
	cast.call("set_typing", 0.8)
	cast._process(0.05)
	var cast_preparing: bool = cast.call("is_preparing")
	check(cast_hand.position.z > poised_z - 0.02 and not cast_preparing,
		"cast hands stay on keyboard when working takes over from preparing")
	cast.call("set_mood", &"content")
	cast.call("set_typing", 0.0)
	cast.call("set_preparing", 4.0)
	cast._process(0.4)
	cast.call("set_preparing", 0.0)
	for i in 10:
		cast._process(0.08)
	check(cast_hand.position.z < idle_hand_z + 0.02, "cast hands relax back to idle when preparing is cancelled")
	cast.free()

	var helper := Team.Miniature.new(&"bot", "h-prep")
	root.add_child(helper)
	var h_head := helper.get_node("Head") as Node3D
	var h_hand := helper.get_node("Hand1") as Node3D
	helper.pose({"attention":"idle"}, false, false, false)
	helper.set_attention(Vector3(1.5, 0.4, 2.0), 1.8)
	helper._process(0.4)
	var h_idle_z := h_hand.position.z
	helper.set_listening(true)
	helper._process(0.2)
	helper.set_listening(false)
	helper.acknowledge_send()
	helper.set_preparing(4.0)
	for i in 12:
		helper._process(0.08)
	check(h_hand.position.z > h_idle_z + 0.05 and h_head.rotation.x > 0.35 and absf(h_head.rotation.y) < 0.2,
		"helper turns to laptop and moves hands onto keys after nod while preparing")
	helper.set_preparing(0.0)
	for i in 10:
		helper._process(0.08)
	check(h_hand.position.z < h_idle_z + 0.02 and h_head.rotation.y > 0.25,
		"helper relaxes back to idle when preparing is cancelled")
	helper.free()
