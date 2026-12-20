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
	check(counts[&"glance"] > counts[&"coffee"], "glance is more common than coffee (%s)" % [counts])
	check(counts[&"coffee"] > counts[&"cigar"], "coffee is more common than cigar (%s)" % [counts])
	check(counts[&"cigar"] > 0, "cigar still happens over a long idle run (%s)" % [counts])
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
	var smoke := actor.find_child("CigarSmoke", true, false) as CPUParticles3D
	check(smoke != null and smoke.emitting and smoke.layers == 2, "cigar smoke emits on layer 2")
	check(smoke.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "cigar smoke is shadowless")
	check(desk.find_children("*", "Light3D", true, false).size() == lights_before, "cigar adds no Light3D")
	for mesh: MeshInstance3D in cigar.find_children("*", "MeshInstance3D", true, false):
		check(mesh.layers == 2 and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "cigar mesh is layer 2 shadowless")
	# Speaking must immediately clear cigar.
	actor.set_speaking(0.5)
	check(actor.find_child("Cigar", true, false) == null, "speaking immediately clears cigar")
	# Reduced motion must also clear cigar.
	actor.set_speaking(0.0)
	cues.trigger_habit(&"cigar")
	cues.advance(1.5, 23.0)
	actor._process(0.1)
	check(actor.find_child("Cigar", true, false) != null, "cigar reappears before reduced motion")
	cues.apply(agent, false, true)
	check(actor.find_child("Cigar", true, false) == null, "reduced motion removes cigar")
	# Switching into working cancels cigar immediately on apply() without waiting for advance().
	cues.apply(agent, false, false)
	cues.trigger_habit(&"cigar")
	cues.advance(1.5, 23.0)
	actor._process(0.1)
	check(actor.find_child("Cigar", true, false) != null, "cigar active before work resumes")
	cues.apply(agent.merged({"attention": "working"}, true), false, false)
	check(actor.find_child("Cigar", true, false) == null, "entering working cancels cigar immediately on apply")
	desk.free()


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
			var steps := ceili(Habits.DURATIONS[habit] / 0.25) + 1
			for _tick in steps:
				cues.advance(0.25, 23.0)
				actor._process(0.05)
			check(mug.transform.is_equal_approx(coaster), "%s %s returns mug" % [species, habit])
			check(actor.find_child("Cigar", true, false) == null, "%s %s cleans up cigar" % [species, habit])
	desk.free()
