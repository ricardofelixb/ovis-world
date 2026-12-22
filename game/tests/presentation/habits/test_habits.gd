extends "res://tests/case.gd"

const Habits = preload("res://core/presentation/desk_habits.gd")
const Cast = preload("res://characters/cast/cast.gd")
const Cues = preload("res://core/presentation/desk_cues.gd")
const HeroDesk = preload("res://worlds/meridian/desk/hero_desk.tscn")


func test_rarity_tiers_cooldowns_and_no_immediate_repeats() -> void:
	var counts: Dictionary[StringName, int] = {&"glance": 0, &"stretch": 0, &"coffee": 0, &"cigar": 0}
	var last := &""
	var repeats := 0
	var last_cigar := -INF
	var shortest_cigar := INF
	var longest_cigar := 0.0
	var cigar_cooldown_ok := true
	var habits := Habits.new()
	habits.configure("agent-alpha", 1337)
	var clock := 0.0
	for _step in 48000: # 800 simulated minutes at 1 s steps
		var prev := habits.active
		habits.advance(1.0, &"idle", 14.0, false, false)
		clock += 1.0
		if habits.active != &"" and prev == &"":
			counts[habits.active] += 1
			if habits.active == last:
				repeats += 1
			last = habits.active
			if habits.active == &"cigar":
				if clock - last_cigar < Habits.COOLDOWNS[&"cigar"] - 0.5:
					cigar_cooldown_ok = false
				last_cigar = clock
				shortest_cigar = minf(shortest_cigar, habits.duration)
				longest_cigar = maxf(longest_cigar, habits.duration)
	check(counts[&"glance"] > counts[&"coffee"], "glance is more common than coffee (%s)" % [counts])
	check(counts[&"coffee"] > counts[&"cigar"], "coffee is more common than cigar (%s)" % [counts])
	check(45.0 <= shortest_cigar and shortest_cigar < longest_cigar and longest_cigar <= 70.0,
		"scheduled cigars vary within 45 to 70 seconds, got %.1f to %.1f" % [shortest_cigar, longest_cigar])
	habits.force_habit(&"cigar")
	check(habits.duration == 54.0, "forced cigars use a predictable 54-second break")
	check(repeats == 0, "never repeats the same habit back to back, got %d" % repeats)
	check(cigar_cooldown_ok, "cigar respects its minimum cooldown")


func test_context_weights_hour_work_and_post_finish() -> void:
	var habits := Habits.new()
	habits.configure("agent-neutral", 7)
	var morning_coffee := habits.weight_for(&"coffee", &"idle", 8.5, false)
	var morning_cigar := habits.weight_for(&"cigar", &"idle", 8.5, false)
	var night_coffee := habits.weight_for(&"coffee", &"idle", 23.0, false)
	var night_cigar := habits.weight_for(&"cigar", &"idle", 23.0, false)
	check(morning_coffee > night_coffee, "morning boosts coffee weight")
	check(night_cigar > morning_cigar * 4.0, "late night strongly boosts cigar over morning")
	check(habits.weight_for(&"stretch", &"working", 14.0, false) == 0.0, "no stretch while working")
	check(habits.weight_for(&"cigar", &"working", 23.0, false) == 0.0, "no cigar while working")
	check(habits.weight_for(&"coffee", &"working", 10.0, false) > 0.0, "coffee allowed during work pauses")
	var base_cigar := habits.weight_for(&"cigar", &"idle", 14.0, false)
	var finish_cigar := habits.weight_for(&"cigar", &"idle", 14.0, true)
	var base_stretch := habits.weight_for(&"stretch", &"idle", 14.0, false)
	var finish_stretch := habits.weight_for(&"stretch", &"idle", 14.0, true)
	check(finish_cigar > base_cigar * 2.0, "finishing a long task boosts cigar odds")
	check(finish_stretch > base_stretch * 1.5, "finishing a long task boosts stretch odds")


func test_per_agent_personality_and_staggered_schedules() -> void:
	var min_coffee := INF
	var max_coffee := 0.0
	var min_cigar := INF
	var max_cigar := 0.0
	var first_waits: Dictionary[int, bool] = {}
	for i in 24:
		var h := Habits.new()
		h.configure("desk-agent-%d" % i, 99)
		var coffee_w := h.weight_for(&"coffee", &"idle", 14.0, false)
		var cigar_w := h.weight_for(&"cigar", &"idle", 23.0, false)
		min_coffee = minf(min_coffee, coffee_w)
		max_coffee = maxf(max_coffee, coffee_w)
		min_cigar = minf(min_cigar, cigar_w)
		max_cigar = maxf(max_cigar, cigar_w)
		first_waits[roundi(h.wait_remaining * 10.0)] = true
	check(max_coffee > min_coffee * 1.5, "agents vary in coffee affinity")
	check(max_cigar > min_cigar * 2.0, "agents vary in cigar affinity")
	check(first_waits.size() > 10, "desks stagger their initial habit waits")


func test_interruption_clears_active_habit_immediately() -> void:
	var habits := Habits.new()
	habits.configure("agent-busy", 42)
	habits.force_habit(&"cigar")
	check(habits.active == &"cigar", "forced cigar starts")
	habits.advance(0.2, &"working", 23.0, false, false)
	check(habits.active == &"", "entering working state cancels cigar")
	habits.force_habit(&"coffee")
	habits.advance(0.2, &"working", 10.0, false, true)
	check(habits.active == &"", "live terminal output cancels coffee")
	habits.force_habit(&"coffee")
	habits.advance(0.2, &"idle", 10.0, true, false)
	check(habits.active == &"", "speaking cancels coffee")
	habits.force_habit(&"stretch")
	habits.advance(0.2, &"blocked", 10.0, false, false)
	check(habits.active == &"", "blocked state cancels stretch")


func test_coffee_steams_without_work_and_leaves_wisps_behind_on_a_sip() -> void:
	var desk := HeroDesk.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var mug := desk.get_node("mug") as Node3D
	var cues := Cues.new()
	cues.mount(desk)
	var agent := {"key": "coffee", "species": "bot", "attention": "idle"}
	var mist: GeometryInstance3D = cues._vapour
	for status: String in ["waiting", "idle"]:
		cues.apply(agent.merged({"attention": status}, true), false, false)
		check(mist.is_visible_in_tree() and mist.is_processing(), "%s mug still steams" % status)
		check(not cues.steam and not cues.is_typing_burst() and not cues._spill.visible,
			"hot coffee does not signal work at a %s desk" % status)
	check(mist.layers == 2 and mist.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"steam stays shadowless on the movable layer")
	var trail := mist.material_override as ShaderMaterial
	check(trail != null, "steam draws a soft trail instead of opaque particle outlines")
	if trail:
		var rim := mug.to_global(Vector3.UP * 0.1)
		mist.call(&"_process", 0.5)
		cues.trigger_habit(&"coffee")
		cues.advance(1.6, 10.0)
		(cues.actor as Cast)._process(0.1)
		mist.call(&"_process", 0.1)
		var origins: PackedVector4Array = trail.get_shader_parameter(&"origins")
		var fresh := origins[0]
		var old := origins[-1]
		check(fresh.w > 0.0 and Vector3(fresh.x, fresh.y, fresh.z).distance_to(mug.to_global(Vector3.UP * 0.1)) < 0.01,
			"new steam follows the lifted, tilted rim")
		check(old.w > 0.0 and Vector3(old.x, old.y, old.z).distance_to(rim) < 0.01,
			"existing steam stays over the coaster")
	cues.apply(agent, false, true)
	check(not mist.visible and not mist.is_processing(), "reduced motion stops coffee steam")
	desk.free()


func test_cast_coffee_lifts_mug_and_restores_on_interrupt_or_free() -> void:
	var desk := HeroDesk.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var mug := desk.get_node("mug") as Node3D
	var coaster := mug.transform
	var cues := Cues.new()
	cues.mount(desk)
	var agent := {"key": "bot-1", "species": "bot", "attention": "idle", "freshness": "live"}
	cues.apply(agent, false, false)
	var actor := cues.actor as Cast
	check(actor != null, "bot cast mounted")
	cues.trigger_habit(&"coffee")
	cues.advance(1.6, 10.0)
	actor._process(0.1)
	check(mug.transform.origin.y > coaster.origin.y + 0.12, "coffee lifts mug above coaster")
	for mesh: MeshInstance3D in mug.find_children("*", "MeshInstance3D", true, false):
		check(mesh.layers == 2, "movable mug stays on layer 2")
	# Interrupt with blocked status: mug must snap right back to coaster.
	cues.apply(agent.merged({"attention": "blocked", "needsYou": true}, true), false, false)
	actor._process(0.05)
	check(mug.transform.is_equal_approx(coaster), "blocked interrupt returns mug to coaster")
	# Interrupt by freeing/vacating desk mid-sip: mug must also return to coaster.
	cues.apply(agent, false, false)
	actor = cues.actor as Cast
	cues.trigger_habit(&"coffee")
	cues.advance(1.6, 10.0)
	actor._process(0.1)
	check(mug.transform.origin.y > coaster.origin.y + 0.12, "mug lifted again before vacate")
	cues.apply({}, false, false)
	check(mug.transform.is_equal_approx(coaster), "vacating desk returns mug to coaster")
	desk.free()


func test_cigar_trail_thickens_on_draws_and_outlasts_the_prop() -> void:
	var desk := HeroDesk.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var cues := Cues.new()
	cues.mount(desk)
	var agent := {"key": "smoker", "species": "bot", "attention": "idle"}
	cues.apply(agent, false, false)
	var actor := cues.actor as Cast
	cues.trigger_habit(&"cigar")
	var smoke := actor.find_child("CigarSmoke", true, false) as GeometryInstance3D
	var trail := smoke.material_override as ShaderMaterial
	check(trail != null, "cigar smoke has a continuous trail")
	check(not smoke.is_processing(), "only the hand pose advances smoke, never the coffee loop")
	var resting := 0.0
	for tick in range(1, 541):
		cues.advance(0.1, 23.0)
		actor._process(0.1)
		if not trail or tick not in [13, 35, 61, 90, 170, 539]:
			continue
		var origins: PackedVector4Array = trail.get_shader_parameter(&"origins")
		var fresh := origins[0]
		if tick == 13:
			resting = fresh.w
			check(resting > 0.0, "warm ember leaves a fine trail before drawing")
		elif tick in [35, 170]:
			check(fresh.w > resting * 1.5, "each draw feeds fuller smoke")
			var ember := actor.find_child("Ember", true, false) as Node3D
			check(ember.global_position.distance_to(Vector3(fresh.x, fresh.y, fresh.z)) < 0.015,
				"the new trail starts at the posed ember")
		elif tick == 61:
			var lingering := false
			for old in origins:
				if old.w > resting * 1.5 and Vector3(old.x, old.y, old.z).distance_to(Vector3(fresh.x, fresh.y, fresh.z)) > 0.1:
					lingering = true
			check(lingering, "the draw hangs in the air as the hand moves away")
		elif tick == 90:
			check(is_equal_approx(fresh.w, resting), "only the fine trail remains between draws")
		else:
			check(is_zero_approx(fresh.w) and smoke.is_visible_in_tree(), "tucking stops emission without hiding old smoke")
	cues.advance(0.1, 23.0)
	actor._process(0.1)
	cues.apply(agent, false, false)
	check(not actor.find_child("Cigar", true, false) and is_instance_valid(smoke) and smoke.is_visible_in_tree(),
		"a normal finish and idle refresh leave the smoke to disperse")
	actor._process(4.0)
	check(not is_instance_valid(smoke), "the spent trail frees itself")
	desk.free()


func test_cast_cigar_spawns_layer2_smoke_without_lights_and_cleans_up() -> void:
	var desk := HeroDesk.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var cues := Cues.new()
	cues.mount(desk)
	var agent := {"key": "crab-1", "species": "crab", "attention": "idle", "freshness": "live"}
	cues.apply(agent, false, false)
	var actor := cues.actor as Cast
	var lights_before := desk.find_children("*", "Light3D", true, false).size()
	cues.trigger_habit(&"cigar")
	cues.advance(2.6, 23.0)
	actor._process(0.1)
	var cigar := actor.find_child("Cigar", true, false) as Node3D
	check(cigar != null and cigar.visible, "cigar prop exists during cigar habit")
	var smoke := actor.find_child("CigarSmoke", true, false) as GeometryInstance3D
	check(smoke != null and smoke.is_visible_in_tree() and smoke.layers == 2, "cigar smoke emits on layer 2")
	check(smoke.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "cigar smoke is shadowless")
	check(desk.find_children("*", "Light3D", true, false).size() == lights_before, "cigar adds no Light3D")
	for mesh: MeshInstance3D in cigar.find_children("*", "MeshInstance3D", true, false):
		check(mesh.layers == 2 and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "cigar mesh is layer 2 shadowless")
	# Speaking must immediately clear cigar.
	actor.set_speaking(0.5)
	check(actor.find_child("Cigar", true, false) == null and not is_instance_valid(smoke), "speaking immediately clears cigar and smoke")
	# Reduced motion must also clear cigar.
	actor.set_speaking(0.0)
	cues.trigger_habit(&"cigar")
	cues.advance(1.5, 23.0)
	actor._process(0.1)
	check(actor.find_child("Cigar", true, false) != null, "cigar reappears before reduced motion")
	cues.apply(agent, false, true)
	check(actor.find_child("Cigar", true, false) == null and not actor.find_child("CigarSmoke", true, false), "reduced motion removes cigar and smoke")
	# Interrupt a later draw without waiting for another advance(). A new key
	# with the same species reuses the actor, but must not inherit the prop.
	for interrupt: String in ["working", "blocked", "output", "replacement"]:
		cues.apply(agent, false, false)
		cues.trigger_habit(&"cigar")
		cues.advance(30.5, 23.0)
		actor._process(0.1)
		var active_smoke := actor.find_child("CigarSmoke", true, false) as GeometryInstance3D
		check(active_smoke != null and active_smoke.is_visible_in_tree(), "smoking before %s" % interrupt)
		match interrupt:
			"output": cues.output(0.8, Color.WHITE)
			"replacement": cues.apply(agent.merged({"key": "crab-2"}, true), false, false)
			_: cues.apply(agent.merged({"attention": interrupt}, true), false, false)
		check(cues._habits.active == &"", "%s immediately cancels the habit" % interrupt)
		check(not is_instance_valid(active_smoke) and cues.actor.find_child("Cigar", true, false) == null,
			"%s immediately removes cigar and smoke" % interrupt)
	desk.free()


func test_syllable_emphasis_leaves_no_nod_or_jaw_offset_at_rest() -> void:
	var actor := Cast.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(actor)
	for species: StringName in [&"bot", &"pi", &"crab", &"penguin", &"arch", &"herald"]:
		actor.set_species(species)
		var head := actor.get_node("Head") as Node3D
		var jaw := head.get_node("Jaw") as Node3D
		var rest := head.rotation.x
		actor.set_speaking(.25)
		actor._process(0)
		check(is_equal_approx(head.rotation.x, rest) and jaw.visible, "unstressed speech stays level")
		actor.set_speaking(.95, -.6)
		actor._process(0)
		var nod := head.rotation.x - rest
		check(nod > .005 and nod < .04, "%s nods slightly on stress" % species)
		actor.set_speaking(0)
		check(is_equal_approx(head.rotation.x, rest) and not actor.is_speaking(), "stop removes the nod")
		check(is_zero_approx(jaw.rotation.x) if species == &"penguin" else not jaw.visible,
			"%s stops immediately, without waiting for the next process tick" % species)
	actor.free()


func test_working_heads_tilt_from_the_neck() -> void:
	var actor := Cast.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(actor)
	actor.set_reduced_motion(true)
	actor.set_mood(&"stab")
	for species: StringName in [&"crab", &"arch", &"bot"]:
		actor.set_species(species)
		var head := actor.get_node("Head") as MeshInstance3D
		var box := head.mesh.get_aabb()
		var chin := Vector3(0, box.position.y, box.end.z)
		var heading := Basis(Vector3.UP, head.rotation.y)
		var tucked := (heading.inverse() * (head.transform * chin)).z
		check(head.rotation.x > .3, "%s looks down" % species)
		check(tucked > chin.z - .02, "%s keeps its chin in front of its chest" % species)
	actor.set_species(&"crab")
	# The largest turn a desk asks for.
	actor.set("_reading", Vector2(.15, -.54))
	actor._pose(0)
	var block := actor.get_node("Body") as Node3D
	check(is_equal_approx(block.rotation.y, (actor.get_node("Head") as Node3D).rotation.y),
		"Claude turns as one block")
	actor.free()


func _check_cigar_puffs(cues: Cues, actor: Cast, species: String) -> void:
	var cigar := actor.find_child("Cigar", true, false) as Node3D
	check(cigar != null, "%s has a cigar" % species)
	if not cigar:
		return
	var ember := (cigar.get_node("Ember") as MeshInstance3D).mesh.surface_get_material(0) as StandardMaterial3D
	var max_dist := 0.065 if species == "penguin" else 0.032
	var puffs := 0
	var last_draw := -INF
	var drawing := false
	var duration := cues._habits.duration
	for _tick in range(1, ceili(duration / 0.25)):
		cues.advance(0.25, 23.0)
		actor._process(0.25)
		var t := cues._habits.elapsed
		var tip := cigar.to_global(Vector3(0.0, 0.0, Cast.CIGAR_MOUTHPIECE_Z))
		var distance := tip.distance_to(actor.mouth_position())
		var heat := ember.emission_energy_multiplier
		if distance <= max_dist and not drawing:
			if puffs == 0:
				check(t >= 2.0 and t <= 3.0, "%s raises the cigar before drawing" % species)
			else:
				check(t - last_draw >= 12.0 and t - last_draw <= 15.0, "%s spaces out puffs at %.2fs" % [species, t])
			last_draw = t
			puffs += 1
			drawing = true
		elif distance > max_dist and drawing:
			check(t - last_draw >= 2.0 and t - last_draw <= 3.0, "%s draws slowly at %.2fs" % [species, last_draw])
			check(t <= duration - 3.5, "%s finishes drawing before tucking away" % species)
			drawing = false
		if t - last_draw == 1.0:
			check(drawing and heat > 5.0, "%s brightens the ember at the mouth" % species)
		elif t - last_draw == 6.0:
			check(distance > 0.12 and heat > 0.0 and heat < 3.0, "%s rests with a warm ember between puffs" % species)
	check(puffs == 4 and not drawing, "%s takes four complete puffs in 54 seconds, got %d" % [species, puffs])
	cues.advance(0.25, 23.0)


func test_all_six_cast_species_run_all_habits_cleanly() -> void:
	var desk := HeroDesk.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var mug := desk.get_node("mug") as Node3D
	var coaster := mug.transform
	var cues := Cues.new()
	cues.mount(desk)
	for species: String in ["bot", "crab", "penguin", "arch", "herald", "pi"]:
		var agent := {"key": "s-" + species, "species": species, "attention": "idle", "freshness": "live"}
		cues.apply(agent, false, false)
		var actor := cues.actor as Cast
		for habit: StringName in [&"glance", &"stretch", &"coffee", &"cigar"]:
			cues.trigger_habit(habit)
			if habit == &"cigar":
				_check_cigar_puffs(cues, actor, species)
			else:
				for _tick in ceili(Habits.DURATIONS[habit] / 0.1) + 1:
					cues.advance(0.1, 23.0)
					actor._process(0.1)
			check(mug.transform.is_equal_approx(coaster), "%s %s returns mug" % [species, habit])
			check(actor.find_child("Cigar", true, false) == null, "%s %s cleans up cigar" % [species, habit])
	# Sweep the raise, first puff and tuck at 60 FPS. Sample the repeated arcs
	# and long rests more sparsely on both look sides.
	cues.apply({"key": "bot-sweep", "species": "bot", "attention": "idle", "freshness": "live"}, false, false)
	var bot := cues.actor as Cast
	var hand := bot.get_node("Hand1") as MeshInstance3D
	var head := bot.get_node("Head") as MeshInstance3D
	var verts: PackedVector3Array = hand.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	for look_side: int in [-1, 1]:
		bot._time = 2.25
		cues.trigger_habit(&"cigar", look_side)
		var max_clipped := 0
		var worst_t := 0.0
		while cues._habits.active == &"cigar":
			var t := cues._habits.elapsed
			var dt := 1.0 / 60.0 if t < 6.5 or t > cues._habits.duration - 2.0 else 0.15
			cues.advance(dt, 23.0)
			bot._process(dt)
			var head_to_hand := head.global_transform.affine_inverse() * hand.global_transform
			var clipped := 0
			for v in verts:
				var p := head_to_hand * v
				if absf(p.x) < 0.243 and absf(p.y) < 0.168 and p.z < 0.193:
					clipped += 1
			if clipped > max_clipped:
				max_clipped = clipped
				worst_t = cues._habits.elapsed
		check(max_clipped == 0, "bot hand stays clear of visor for look_side %d (%d verts at %.2fs)" % [look_side, max_clipped, worst_t])
	desk.free()


func test_post_finish_boost_waits_for_celebration_and_keeps_unread_flag() -> void:
	var desk := HeroDesk.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var flag := desk.get_node("flag") as Node3D
	var cues := Cues.new()
	cues.mount(desk)
	var working := {"key": "fin-1", "species": "bot", "attention": "working", "freshness": "live"}
	cues.apply(working, false, false)
	for _i in 35:
		cues.advance(1.0, 23.0)
	var done := {"key": "fin-1", "species": "bot", "attention": "done", "mood": "happy",
		"freshness": "live", "finish": {"pc": "m", "pane": "p", "epoch": "e", "id": 1}}
	cues.apply(done, false, false)
	var actor := cues.actor as Cast
	# Still celebrating: habit window must not expire and no habit starts yet.
	check(actor.is_celebrating(), "cast celebrates on new finish")
	cues.advance(0.5, 23.0)
	actor._process(0.5)
	check(cues._habits.active == &"", "no habit starts during celebration")
	# Even after celebration ends while finishSeen is still false, unread flag
	# stays raised and the pet can take its boosted post-finish break.
	actor._process(1.0)
	check(not actor.is_celebrating(), "celebration ends after 1.35s")
	check(cues._habits._after_finish and cues._habits._finish_left > 85.0, "post-finish window stays intact until celebration finishes")
	var started := false
	for _i in 25:
		cues.advance(1.0, 23.0)
		actor._process(0.1)
		if cues._habits.active != &"":
			started = true
			break
	check(started, "pet takes boosted post-finish break while finish stays unread")
	check(cues.finished and is_zero_approx(flag.rotation_degrees.z), "unread flag stays raised independently of habit")
	# Unrelated mirror refresh while unread does not cancel the active break.
	var active_before := cues._habits.active
	cues.apply(done.duplicate(true), false, false)
	check(cues._habits.active == active_before, "unread refresh keeps active post-finish habit")
	desk.free()


func test_working_sip_waits_for_burst_pause_and_defers_next_burst() -> void:
	var desk := HeroDesk.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var cues := Cues.new()
	cues.mount(desk)
	var working := {"key": "work-1", "species": "bot", "attention": "working", "freshness": "live"}
	cues.apply(working, false, false)
	# Drive into an active local typing burst.
	cues._burst = 0.7
	cues._remaining = 2.0
	cues._habits.wait_remaining = 0.05
	cues.advance(0.1, 9.0)
	check(cues._habits.active == &"", "habit does not start mid local typing burst")
	# Once between bursts, a working sip can start and defers the next burst.
	cues._burst = 0.0
	cues._remaining = 0.2
	cues.trigger_habit(&"coffee")
	cues.advance(0.5, 9.0)
	check(cues._habits.active == &"coffee" and cues._burst == 0.0, "active working sip defers local typing bursts")
	# Measured output still interrupts the sip immediately.
	cues.output(0.8, Color.WHITE)
	cues.advance(0.1, 9.0)
	check(cues._habits.active == &"", "measured output interrupts working sip")
	desk.free()


func test_species_change_cancels_active_sip_and_restores_mug() -> void:
	var desk := HeroDesk.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var mug := desk.get_node("mug") as Node3D
	var coaster := mug.transform
	var cues := Cues.new()
	cues.mount(desk)
	var agent := {"key": "same-key", "species": "bot", "attention": "idle", "freshness": "live"}
	cues.apply(agent, false, false)
	cues.trigger_habit(&"coffee")
	cues.advance(1.6, 10.0)
	(cues.actor as Cast)._process(0.1)
	check(mug.transform.origin.y > coaster.origin.y + 0.12, "bot lifted mug")
	# Change species on the same key mid-sip.
	cues.apply(agent.merged({"species": "crab"}, true), false, false)
	cues.advance(0.1, 10.0)
	(cues.actor as Cast)._process(0.1)
	check(cues._habits.active == &"", "species swap cancels active habit")
	check(mug.transform.is_equal_approx(coaster), "species swap restores mug and keeps it down")
	# In-place Cast.set_species also clears an active habit cleanly.
	var actor := cues.actor as Cast
	cues.trigger_habit(&"cigar")
	cues.advance(1.5, 23.0)
	actor._process(0.1)
	check(actor.find_child("Cigar", true, false) != null, "cigar mounted before in-place species change")
	actor.set_species(&"pi")
	cues.advance(0.1, 23.0)
	actor._process(0.1)
	check(cues._habits.active == &"", "in-place set_species cancels scheduled habit")
	check(actor.find_child("Cigar", true, false) == null, "in-place set_species keeps cigar cleared on next tick")
	desk.free()


func test_interrupted_cigar_enforces_cooldown() -> void:
	var habits := Habits.new()
	habits.configure("smoker-1", 11)
	habits.force_habit(&"cigar")
	habits.advance(0.25, &"idle", 23.0, false, false)
	# Interrupt early once the cigar has visibly started appearing.
	habits.advance(0.1, &"idle", 23.0, true, false)
	check(habits.active == &"", "speech interrupts cigar")
	var early_cigar := false
	var cooldown := Habits.COOLDOWNS[&"cigar"]
	check(cooldown == 240.0, "the cigar cooldown is four minutes")
	for _sec in range(1, int(cooldown)):
		habits.advance(1.0, &"idle", 23.0, false, false)
		if habits.active == &"cigar":
			early_cigar = true
			break
	check(not early_cigar, "interrupted cigar still enforces the full cooldown")
