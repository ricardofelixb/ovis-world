extends "res://tests/case.gd"

const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")
const Idle = preload("res://worlds/meridian/desk/idle_screen.gd")
const Pendant = preload("res://worlds/meridian/pendant.gd")


func test_reconnecting_does_not_replay_a_celebration() -> void:
	var cues := preload("res://core/presentation/desk_cues.gd").new()
	var done := {"key":"a", "attention":"done", "finish":{"pc":"m", "pane":"p", "epoch":"e", "id":2}}
	cues.apply(done, false, false)
	check(cues.pose == &"done-unseen", "celebrate a new finish")
	cues.apply(done, true, false)
	cues.apply(done.duplicate(true), false, false)
	check(cues.pose == &"idle", "a reconnect is not a new finish")
	cues.apply({"key":"a", "attention":"working"}, false, false)
	done.finish.id = 3
	cues.apply(done, false, false)
	check(cues.pose == &"done-unseen", "a later finish celebrates again")


func test_stale_patch_and_revision_gap_dim_without_a_followup_frame() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var loader := Loader.new()
	root.add_child(loader)
	loader.switch_to(&"testbench")
	var desk := loader.binder
	var working := {"key":"a", "attention":"working"}
	for base: int in [1, 9]:
		session.link.receive({"type":"world.snapshot", "v":1, "rev":1, "agents":{"a":working}, "machines":{}})
		check(desk.stations[0].cues.steam, "fresh state")
		session.link.receive({"type":"world.patch", "v":1, "rev":2, "baseRev":base, "ops":[], "needsSnapshot":base == 1})
		check(not desk.stations[0].cues.steam and desk.board.header == "RECONNECTING", "dim immediately on stale or rejected patch")
	session.mirror.apply({"type":"world.snapshot", "rev":3, "machines":{}, "agents":{}})
	loader.free()


func test_status_edges_do_not_invent_output() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var loader := Loader.new()
	root.add_child(loader)
	loader.switch_to(&"testbench")
	var binder := loader.binder
	var counts: Array[int] = []
	binder.needs_you_changed.connect(func(n: int) -> void: counts.append(n))
	var cues := binder.stations[0].cues
	check(not cues.steam and not cues.raised and cues.intensity == 0, "quiet on startup")
	var a := {"key":"a", "machineId":"pc", "label":"Ada", "attention":"blocked", "needsYou":true}
	for state: String in ["blocked", "blocked", "working", "done", "done", "idle"]:
		a.attention = state
		a.needsYou = state == "blocked"
		session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{}, "agents":{"a":a.duplicate()}})
		check(cues.raised == (state == "blocked") and cues.steam == (state == "working"), "immediate cues: " + state)
		check(cues.pose == ("done-unseen" if state == "done" else state), "map status to mascot")
		check(cues.intensity == 0, "status isn't terminal activity")
	check(counts == [1, 0], "notify only on edges")
	session.mirror.apply({"type":"world.snapshot", "rev":2, "machines":{}, "agents":{}})
	loader.free()


func test_finished_desk_keeps_steady_mint_glow_and_raised_flag_until_seen() -> void:
	var desk := preload("res://worlds/meridian/desk/hero_desk.tscn").instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var cues := preload("res://core/presentation/desk_cues.gd").new()
	cues.mount(desk)
	var screen := desk.get_node("Terminal/Idle") as Idle
	var flag := desk.get_node("flag") as Node3D
	var bulb := desk.get_node("lamp/Bulb") as SpotLight3D
	var done := {"key":"a", "attention":"done", "freshness":"live", "finish":{"pc":"m", "pane":"p", "epoch":"e", "id":1}}
	cues.apply(done, false, true)
	screen.show_agent(done, false)
	check(cues.finished and not cues.raised, "unseen finish marks finished cue, not blocked")
	check(is_zero_approx(flag.rotation_degrees.z), "unseen finish raises the desk flag")
	check(bulb.light_color == Color("89e6c4") and bulb.light_energy > 3.0, "steady mint lamp glow on finished desk")
	check(screen.alert == "Finished", "idle monitor shows finished banner while unseen")
	var sheep := cues.actor as Node3D
	check(sheep != null, "sheep spawned on desk")
	if sheep:
		for i in 60:
			sheep.call("advance", 0.1)
	check(is_zero_approx(flag.rotation.z), "flag stays upright after one-shot celebration ends")
	var seen := done.merged({"finishSeen":true}, true)
	cues.apply(seen, false, true)
	screen.show_agent(seen, false)
	check(not cues.finished and not cues.raised, "seen finish clears finished cue")
	check(is_equal_approx(flag.rotation_degrees.z, -96.0), "seen finish lowers the desk flag")
	check(bulb.light_color == Color("ffdeb9") and is_equal_approx(bulb.light_energy, 1.4), "lamp returns to warm idle")
	check(screen.alert == "", "idle monitor clears finished banner once seen")
	if sheep:
		for i in 10:
			sheep.call("advance", 0.1)
	check(is_equal_approx(flag.rotation_degrees.z, -96.0), "flag stays lowered once seen")
	var helper_done := done.merged({"helper":true}, true)
	cues.apply(helper_done, false, true)
	check(not cues.finished and is_equal_approx(flag.rotation_degrees.z, -96.0), "helpers do not raise finished desk cue")
	desk.free()


func _step_fade(pendant: Pendant, seconds := 0.56) -> Tween:
	var fade: Tween = pendant.get("_fade")
	if fade:
		fade.custom_step(seconds)
	return fade


func test_pendant_crossfades_from_the_displayed_tone_and_power() -> void:
	var desk := preload("res://worlds/meridian/desk/hero_desk.tscn").instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var pendant := Pendant.new()
	pendant.shadow_enabled = true
	pendant.light_cull_mask = 1
	pendant.light_bake_mode = Light3D.BAKE_STATIC
	desk.add_child(pendant)
	var halo := pendant.get_child(0, true) as MeshInstance3D
	var glow := halo.get_active_material(0) as StandardMaterial3D
	var fill := pendant.get_child(1, true) as SpotLight3D
	var idle := pendant.light_color
	var base := pendant.light_energy
	var cues := preload("res://core/presentation/desk_cues.gd").new()
	cues.mount(desk, pendant)
	var working := {"key":"a", "attention":"working"}
	var done := {"key":"a", "attention":"done"}
	cues.apply(working, false, false)
	var warm := Color("ffdeb9")
	var mint := Color("89e6c4")
	check(pendant.light_color == warm, "Initial mount lights the current occupant immediately")
	var steady := pendant.light_energy
	var emission := glow.emission_energy_multiplier
	cues.apply(done, false, false)
	check(pendant.light_color == mint and glow.emission == mint and is_equal_approx(pendant.light_energy, base * 1.4),
		"Finish pops straight to bright mint")
	cues._pendant_pulse.custom_step(0.3)
	var accent := pendant.light_energy
	check(accent > steady and accent < base * 1.4, "Mint settles independently of the tone fade")
	cues.apply(working, false, false)
	check(pendant.tone == warm and pendant.light_color == mint and pendant.light_energy == accent,
		"Leaving mint targets warm without snapping out of the accent")
	var fade := _step_fade(pendant, 0.275)
	cues.apply(working.duplicate(), false, false)
	var mid := mint.lerp(warm, 0.5)
	check(fade and fade.is_valid() and pendant.light_color.is_equal_approx(mid) and glow.emission.is_equal_approx(mid),
		"A repeated mirror update leaves both colors halfway to warm")
	var power := pendant.light_energy
	check(is_equal_approx(power, (accent + steady) / 2) and glow.emission_energy_multiplier > emission,
		"The pool and diffuser dim with the color")
	cues.apply({"key":"a", "attention":"idle"}, false, false)
	check(fade and not fade.is_valid() and pendant.light_color.is_equal_approx(mid) and is_equal_approx(pendant.light_energy, power),
		"Interrupting the fade releases from the displayed state")
	var house_fill := pendant.get_child(2, true) as SpotLight3D
	_step_fade(pendant, 0.275)
	check(halo.visible and pendant.light_bake_mode == Light3D.BAKE_DYNAMIC
		and pendant.light_color.is_equal_approx(mid) and glow.emission.is_equal_approx(mid.lerp(Color.BLACK, 0.5))
		and is_equal_approx(pendant.light_energy, power / 2)
		and house_fill != null and house_fill.light_bake_mode == Light3D.BAKE_STATIC
		and is_equal_approx(house_fill.light_energy, base / 2),
		"Release dims the dynamic floor cue toward zero while static house fill returns on the desk")
	pendant.house = 0.0
	check(is_equal_approx(pendant.light_energy, power * Pendant.DAY / 2) and fill.visible and pendant.visible
		and fill.light_color.is_equal_approx(pendant.light_color) and is_equal_approx(fill.light_energy, pendant.light_energy)
		and not house_fill.visible,
		"Daylight rescales the remaining cue and its mascot fill mid-fade")
	_step_fade(pendant, 0.28)
	check(not halo.visible and pendant.light_bake_mode == Light3D.BAKE_STATIC and pendant.light_color == idle
		and not pendant.visible and not fill.visible and not house_fill.visible
		and fill.light_energy == 0 and glow.emission_energy_multiplier == 0,
		"Release restores the bake and hides both lights in daylight")
	cues.apply(working, false, false)
	_step_fade(pendant, 0.275)
	check(pendant.visible and halo.visible and is_equal_approx(pendant.light_energy, steady * Pendant.DAY / 2),
		"Claiming an idle desk fades up from daylight")
	cues.apply(working, false, true)
	check(pendant.light_color == warm and is_equal_approx(pendant.light_energy, steady * Pendant.DAY),
		"Enabling reduced motion finishes an in-flight fade immediately")
	cues.apply({"key":"a", "attention":"waiting"}, false, false)
	_step_fade(pendant, 0.275)
	var amber := Color("ff9c37")
	check(pendant.light_color.is_equal_approx(warm.lerp(amber, 0.5)), "Waiting fades toward amber")
	cues.apply({"key":"b", "attention":"waiting"}, false, false)
	check(pendant.light_color == amber and glow.emission == amber, "A new floor occupant snaps even with the same target")
	desk.free()


func test_night_pendant_fade_keeps_house_and_mascot_fills_visible_at_endpoints() -> void:
	var desk := preload("res://worlds/meridian/desk/hero_desk.tscn").instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var pendant := Pendant.new()
	pendant.shadow_enabled = true
	pendant.light_cull_mask = 1
	pendant.light_bake_mode = Light3D.BAKE_STATIC
	desk.add_child(pendant)
	var fill := pendant.get_child(1, true) as SpotLight3D
	var house_fill := pendant.get_child(2, true) as SpotLight3D
	var cues := preload("res://core/presentation/desk_cues.gd").new()
	cues.mount(desk, pendant)
	var done := {"key":"a", "attention":"done", "freshness":"live", "finish":{"id":1}}
	cues.apply(done, false, false)
	cues.apply(done.merged({"finishSeen":true}, true), false, false)
	# Near the very end of the release fade, cue_energy drops under 0.0005 while house_fill carries the desk light.
	_step_fade(pendant, 0.548)
	check(pendant.visible and house_fill.is_visible_in_tree() and fill.is_visible_in_tree(),
		"night release keeps house and mascot fills visible right up to the final frame")
	_step_fade(pendant, 0.01)
	# Starting a claim fade from idle at night begins with cue_energy == 0 while house_fill is full.
	cues.apply({"key":"a", "attention":"working", "freshness":"live"}, false, false)
	check(pendant.visible and house_fill.is_visible_in_tree() and fill.is_visible_in_tree(),
		"night claim keeps house and mascot fills visible on frame zero")
	desk.free()


func test_overhead_pendant_reads_desk_status_day_and_night() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var room := preload("res://worlds/meridian/meridian.tscn").instantiate() as Node3D
	root.add_child(room)
	var sky := preload("res://worlds/meridian/atmosphere.gd").new()
	room.add_child(sky)
	var binder := preload("res://core/presentation/desk_binder.gd").new()
	room.add_child(binder)
	binder.mount(root.get_node("Session") as SessionState, room, "")
	var station := binder.stations[2]
	var pendant: Pendant = station.slot.get_meta(&"pendant")
	var cues := station.cues
	var idle := pendant.light_color
	sky.capture(23.0, &"clear", true)
	cues.apply({}, false, false)
	var night := pendant.light_energy
	check(pendant.visible and night > 0 and pendant.light_color == idle, "empty desk keeps the dim warm house pool at night")
	sky.capture(13.0, &"clear", true)
	check(not pendant.visible, "empty desk pendant stays off in daylight")
	var agent := {"key":"a", "attention":"working", "freshness":"live"}
	cues.apply(agent, false, false)
	check(pendant.visible and pendant.light_color == Color("ffdeb9") and pendant.light_energy > night, "working desk reads in daylight")
	sky.capture(23.0, &"clear", true)
	check(pendant.visible and pendant.light_color == Color("ffdeb9") and pendant.light_energy > night, "atmosphere keeps a working pendant at night")
	var working := pendant.light_energy
	cues.apply(agent.merged({"attention":"idle"}, true), false, false)
	_step_fade(pendant)
	check(pendant.light_color == idle and is_equal_approx(pendant.light_energy, night), "idle desk matches the empty house pool")
	agent = {"key":"a", "attention":"done", "freshness":"live"}
	cues.apply(agent, false, false)
	check(pendant.light_color == Color("89e6c4") and pendant.light_energy > working, "unseen finish turns mint with an accent")
	var accent := cues._pendant_pulse
	accent.custom_step(1.0)
	check(not accent.is_running() and pendant.light_color == Color("89e6c4") and is_equal_approx(pendant.light_energy, working), "the accent settles and stays mint")
	sky.capture(13.0, &"clear", true)
	check(pendant.visible and pendant.light_color == Color("89e6c4"), "unseen finish stays mint in daylight")
	cues.apply(agent.merged({"finishSeen":true}, true), false, false)
	_step_fade(pendant)
	check(not pendant.visible and pendant.light_color == idle, "seeing the finish releases the pendant")
	cues.apply(agent.merged({"helper":true}, true), false, false)
	check(not pendant.visible and pendant.light_color == idle, "helpers never claim the finish cue")
	var waiting := {"key":"a", "attention":"waiting", "freshness":"live", "needsYou":false, "pendingPrompt":false}
	cues.apply(waiting, false, false)
	_step_fade(pendant)
	var waiting_pulse := cues._pendant_pulse
	var waiting_peak := pendant.light_energy
	check(pendant.visible and pendant.light_color == Color("ff9c37") and waiting_peak > 0.0, "live waiting desk stays amber in daylight without a prompt")
	check(waiting_pulse and waiting_pulse.custom_step(1.7) and pendant.light_energy < waiting_peak, "waiting pendant breathes")
	var flag_raised: bool = station.desk.get_node("flag").get_meta(&"raised")
	check(not flag_raised, "waiting does not raise the desk flag")
	cues.apply(waiting, false, true)
	check(pendant.visible and pendant.light_color == Color("ff9c37") and not cues._pendant_pulse, "reduced motion holds waiting amber steady")
	cues.apply(waiting.merged({"freshness":"stale"}, true), false, false)
	check(not pendant.visible and pendant.light_color == idle, "a stale waiting desk releases the pendant")
	agent = {"key":"a", "attention":"blocked", "freshness":"live", "needsYou":true}
	cues.apply(agent, false, false)
	_step_fade(pendant)
	var pulse := cues._pendant_pulse
	var peak := pendant.light_energy
	check(pendant.visible and pendant.light_color == Color("ff9c37") and pulse.custom_step(1.7) and pendant.light_energy < peak, "needs you breathes amber in daylight")
	cues.apply(agent, false, false)
	check(cues._pendant_pulse == pulse and pulse.custom_step(1.7) and is_equal_approx(pendant.light_energy, peak), "same status keeps breathing without restarting")
	sky.capture(23.0, &"clear", true)
	check(pendant.visible and pendant.light_color == Color("ff9c37") and pulse.is_running(), "night keeps the active amber pulse")
	var approval := {"key":"a", "attention":"approval", "freshness":"live"}
	cues.apply(approval, false, false)
	check(not pulse.is_valid() and pendant.light_color == Color("ff9c37"), "approval stops the old pulse without snapping")
	_step_fade(pendant)
	check(pendant.light_color == Color("ff8a5c"), "approval fades from amber to coral")
	pulse = cues._pendant_pulse
	cues.apply(approval.merged({"attention":"working", "pendingPrompt":true}, true), false, false)
	check(cues._pendant_pulse == pulse and pendant.light_color == Color("ff8a5c"), "a pending prompt claims the same coral pulse even when reported as working")
	cues.apply(approval, false, true)
	check(pendant.light_color == Color("ff8a5c") and not pulse.is_valid() and not cues._pendant_pulse, "reduced motion holds approval steady")
	cues.apply(agent, false, false)
	pulse = cues._pendant_pulse
	cues.apply(agent, true, false)
	check(not pulse.is_valid() and pendant.light_color == idle and is_equal_approx(pendant.light_energy, night), "stale desk returns to house light")
	cues.apply(agent, false, false)
	pulse = cues._pendant_pulse
	cues.apply({}, false, false)
	sky.capture(13.0, &"clear", true)
	check(not pulse.is_valid() and pendant.light_color == idle and not pendant.visible, "vacated desk releases its pendant")
	room.free()


func test_flag_spring_flips_glows_by_status_and_clicks_only_on_live_edges() -> void:
	var desk := preload("res://worlds/meridian/desk/hero_desk.tscn").instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var cues := preload("res://core/presentation/desk_cues.gd").new()
	cues.mount(desk)
	var flag := desk.get_node("flag") as Node3D
	var click := flag.get_node_or_null("FlagClick") as AudioStreamPlayer3D
	check(click != null and click.bus == &"Foley", "spatial flag click audio player mounted on Foley")
	var signal_mats: Array[StandardMaterial3D] = []
	for node in desk.find_children("SM_Pennant*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		for i in mesh.mesh.get_surface_count():
			var base := mesh.mesh.surface_get_material(i) as StandardMaterial3D
			if base and base.resource_name == "Signal":
				signal_mats.append(mesh.get_active_material(i) as StandardMaterial3D)
	check(signal_mats.size() == 3, "all three pennant LODs bind the signal surface")
	check(signal_mats[0] == signal_mats[1] and signal_mats[1] == signal_mats[2], "one desk-local signal material across LODs")
	var signal_mat := signal_mats[0]
	check(signal_mat.emission_enabled and is_zero_approx(signal_mat.emission_energy_multiplier), "signal starts unlit")
	# Initial placement snaps without clicking even with motion enabled.
	var working := {"key":"a", "attention":"working", "freshness":"live"}
	cues.apply(working, false, false)
	check(is_equal_approx(flag.rotation_degrees.z, -96.0) and cues._flag_flips == 0, "initial working desk stays lowered and silent")
	# Live transition to needs-you starts spring raise, clicks once, glows amber, and overshoots vertical before settling.
	var blocked := {"key":"a", "attention":"blocked", "freshness":"live", "needsYou":true}
	cues.apply(blocked, false, false)
	check(cues._flag_flips == 1 and click.stream != null, "live raise plays metallic click")
	var raise_stream := click.stream
	var animating: bool = flag.get_meta(&"flag_animating", false)
	check(animating and is_equal_approx(flag.rotation_degrees.z, -96.0), "live raise animates instead of snapping")
	check(signal_mat.emission == Color("ff9c37") and signal_mat.emission_energy_multiplier > 1.0, "blocked glows amber on pennant")
	var max_angle := -96.0
	for i in 12:
		cues.advance(0.03)
		max_angle = maxf(max_angle, flag.rotation_degrees.z)
		# Repeated refreshes during the swing must not snap or re-trigger audio.
		if i == 3:
			cues.apply(blocked.duplicate(true), false, false)
	check(max_angle > 5.0, "spring raise overshoots vertical: %s" % max_angle)
	check(cues._flag_flips == 1, "refresh during raise does not re-click")
	cues.advance(0.2)
	animating = flag.get_meta(&"flag_animating", false)
	check(is_zero_approx(flag.rotation_degrees.z) and not animating, "raise settles cleanly at 0 deg")
	# Approval shifts pennant glow to coral without re-flipping.
	var approval := {"key":"a", "attention":"approval", "freshness":"live", "pendingPrompt":true}
	cues.apply(approval, false, false)
	check(signal_mat.emission == Color("ff8a5c") and cues._flag_flips == 1, "approval shifts signal to coral without re-clicking")
	# Live unseen finish shifts pennant glow to mint.
	var done := {"key":"a", "attention":"done", "freshness":"live", "finish":{"pc":"m", "pane":"p", "epoch":"e", "id":1}}
	cues.apply(done, false, false)
	check(signal_mat.emission == Color("89e6c4") and signal_mat.emission_energy_multiplier > 1.0, "unseen finish glows mint")
	# Live lowering drops with a stop bounce, plays lower click, and dims the signal.
	cues.apply(done.merged({"finishSeen":true}, true), false, false)
	check(cues._flag_flips == 2 and click.stream != raise_stream, "live lower plays distinct lower clink")
	check(is_zero_approx(signal_mat.emission_energy_multiplier), "lowered flag turns off signal emission")
	cues.advance(0.18)
	var hit_stop := flag.rotation_degrees.z
	cues.advance(0.06)
	var bounce := flag.rotation_degrees.z
	check(is_equal_approx(hit_stop, -96.0) and bounce > -94.0, "lowering bounces lightly off the stop: %s -> %s" % [hit_stop, bounce])
	cues.advance(0.2)
	animating = flag.get_meta(&"flag_animating", false)
	check(is_equal_approx(flag.rotation_degrees.z, -96.0) and not animating, "lower settles flush at -96 deg")
	# Replacement and reduced motion snap immediately without clicking.
	cues.apply({"key":"b", "attention":"blocked", "freshness":"live", "needsYou":true}, false, false)
	check(is_zero_approx(flag.rotation_degrees.z) and cues._flag_flips == 2, "occupant swap snaps silently")
	cues.apply({"key":"b", "attention":"idle", "freshness":"live"}, false, true)
	check(is_equal_approx(flag.rotation_degrees.z, -96.0) and cues._flag_flips == 2, "reduced motion snaps silently")
	# Going stale while raised and reconnecting from stale both snap silently without clicking.
	cues.apply({"key":"b", "attention":"blocked", "freshness":"live", "needsYou":true}, false, true)
	cues.apply({"key":"b", "attention":"blocked", "freshness":"stale"}, true, false)
	animating = flag.get_meta(&"flag_animating", false)
	check(is_equal_approx(flag.rotation_degrees.z, -96.0) and not animating and cues._flag_flips == 2, "live-to-stale snaps lowered silently")
	cues.apply({"key":"b", "attention":"blocked", "freshness":"live", "needsYou":true}, false, false)
	check(is_zero_approx(flag.rotation_degrees.z) and cues._flag_flips == 2, "reconnect from stale snaps silently")
	desk.free()
