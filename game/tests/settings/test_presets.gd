extends "res://tests/case.gd"

const Presets = preload("res://core/settings/presets.gd")
const SessionState = preload("res://core/session.gd")
const SCALES: Dictionary[String, float] = {"low": 0.77, "medium": 1.0, "high": 1.0, "ultra": 1.0}


func test_live_presets_and_saved_overrides() -> void:
	var file := "user://test-graphics-%s.cfg" % Time.get_ticks_usec()
	var settings := Presets.new(file)
	var view := SubViewport.new()
	var room := Environment.new()
	for preset: String in SCALES:
		settings.select(preset)
		settings.apply(view, room)
		check(view.msaa_3d == (Viewport.MSAA_2X if preset == "low" else Viewport.MSAA_4X), preset + " MSAA")
		check(is_equal_approx(view.scaling_3d_scale, SCALES[preset]), preset + " scale")
		check((view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR) == (preset == "low"), "spatial FSR on Low")
		var lods: Dictionary[String, float] = {"low": 3.0, "medium": 1.0, "high": 1.0, "ultra": 0.35}
		var lod := lods[preset]
		check(is_equal_approx(view.mesh_lod_threshold, lod), preset + " LOD threshold")
		var ultra := preset == "ultra"
		check(is_equal_approx(room.volumetric_fog_length, 32.0 if ultra else 14.0), preset + " fog length")
		var row: Dictionary = Presets.ROWS[preset]
		var fade_from: float = row.ss_fade_from
		var fade_to: float = row.ss_fade_to
		check(is_equal_approx(fade_from, 24.0 if ultra else 14.0)
			and is_equal_approx(fade_to, 38.0 if ultra else 22.0), preset + " SSAO/SSIL fade")
		var expected_aniso := Viewport.ANISOTROPY_2X if preset == "low" else (Viewport.ANISOTROPY_16X if preset == "ultra" else Viewport.ANISOTROPY_4X)
		check(view.anisotropic_filtering_level == expected_aniso, "anisotropy")
		var effects := preset in ["high", "ultra"]
		check(room.ssao_enabled == effects and room.ssil_enabled == effects and room.ssr_enabled == effects, "screen effects")
		if preset == "ultra":
			check(room.ssr_max_steps == 64, "ultra SSR steps")
			check(room.volumetric_fog_anisotropy > 0.2 and room.volumetric_fog_length > 14.0, "ultra fog shafts")
	settings.overrides.ssr = false
	check(settings.save() == OK, "save graphics preferences")
	var restored := Presets.new(file)
	restored.apply(view, room)
	check(restored.preset == "ultra" and room.ssil_enabled and not room.ssr_enabled, "restore override")
	restored.select("high")
	restored.apply(view, room)
	check(room.ssr_enabled, "selecting a preset clears overrides without editing its defaults")
	check(view.scaling_3d_scale == 1.0, "returning to High restores native rendering")
	view.free()
	DirAccess.remove_absolute(file)


func test_shadow_quality_follows_the_last_apply_across_instances() -> void:
	var high := Presets.new()
	var ultra := Presets.new()
	high.select("high")
	ultra.select("ultra")
	var view := SubViewport.new()
	for settings: Presets in [high, ultra, high]:
		settings.apply(view, null)
		var expected: int = Presets.ROWS[settings.preset].shadow_q
		check(Presets._shadow_quality == expected, settings.preset + " sets the global filter")
	view.free()


func test_render_scale_crosses_native_both_ways_on_every_preset() -> void:
	var graphics := Presets.new()
	var view := SubViewport.new()
	view.size = Vector2i(2560, 1440)
	for preset: String in SCALES:
		graphics.select(preset)
		view.use_taa = true
		for percent: int in [150, 50, 100, 99, 101, 77]:
			graphics.set_render_scale(percent)
			graphics.apply(view, null)
			var step := "%s at %d%%" % [preset, percent]
			check(is_equal_approx(view.scaling_3d_scale, percent / 100.0), step + " scale")
			check(view.scaling_3d_mode == (Viewport.SCALING_3D_MODE_FSR if percent < 100
				else Viewport.SCALING_3D_MODE_BILINEAR), step + " mode")
			check(view.msaa_3d == (Viewport.MSAA_2X if preset == "low" else Viewport.MSAA_4X)
				and not view.use_taa, step + " keeps the preset's edges")
	view.free()


func test_focus_changes_leave_sampling_alone() -> void:
	var session := preload("res://core/session.gd").new()
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	view.add_child(session)
	var desk := Node3D.new()
	view.add_child(desk)
	var monitor := MeshInstance3D.new()
	monitor.name = "monitor_surface"
	desk.add_child(monitor)
	session.desk_for_agent = func(_key: String) -> Node3D: return desk
	session.graphics.select("ultra")
	session.graphics.set_render_scale(60)
	session.graphics.apply(view, null)
	for key: String in ["lead", "helper", ""]:
		session.focus(key)
		check(session.graphics.focused_monitor() == (monitor if key else null), "track the monitor: " + key)
		check(view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR and is_equal_approx(view.scaling_3d_scale, 0.6),
			"focus keeps the player's scale: " + key)
	check(session.terminal_view.disable_3d and session.terminal_view.scaling_3d_scale == 1.0, "native terminal")
	session.focus("lead")
	desk.free()
	check(session.graphics.focused_monitor() == null, "a freed desk drops its monitor")
	view.free()


func test_render_scale_clamps_persists_and_resets_with_the_preset() -> void:
	var file := "user://test-render-scale-%s.cfg" % Time.get_ticks_usec()
	var settings := Presets.new(file)
	check(settings.render_scale == 100, "High starts at native resolution")
	settings.set_render_scale(20)
	check(settings.render_scale == 50, "render scale clamps to 50")
	settings.set_render_scale(400)
	check(settings.render_scale == 150, "render scale clamps to 150")
	settings.select("low")
	settings.set_render_scale(83)
	check(settings.save() == OK, "save render scale")
	var restored := Presets.new(file)
	check(restored.preset == "low" and restored.render_scale == 83, "a saved value wins over the preset's start")
	restored.select("low")
	check(restored.render_scale == 77, "picking the same preset resets a saved value")
	for preset: String in SCALES:
		restored.set_render_scale(60)
		restored.select(preset)
		check(restored.render_scale == roundi(SCALES[preset] * 100), preset + " start")
	var config := ConfigFile.new()
	for saved: Variant in [null, "120", 120.0, 900]:
		config.set_value("graphics", "preset", "low")
		config.set_value("graphics", "render_scale", saved)
		config.save(file)
		check(Presets.new(file).render_scale == (150 if saved is int else 77), "load %s" % [saved])
	DirAccess.remove_absolute(file)


func test_motion_blur_defaults_clamps_persists_and_survives_preset_switch() -> void:
	var file := "user://test-motion-blur-%s.cfg" % Time.get_ticks_usec()
	var settings := Presets.new(file)
	check(settings.motion_blur == 35, "default motion blur is subtle 35%")
	settings.set_motion_blur(-20)
	check(settings.motion_blur == 0, "motion blur clamps to 0")
	settings.set_motion_blur(150)
	check(settings.motion_blur == 100, "motion blur clamps to 100")
	settings.set_motion_blur(55)
	check(settings.save() == OK, "save motion blur")
	var restored := Presets.new(file)
	check(restored.motion_blur == 55, "motion blur persists across reload")
	restored.select("low")
	check(restored.motion_blur == 55, "switching preset keeps motion blur")
	DirAccess.remove_absolute(file)


func test_settings_card_adjusts_motion_blur_slider() -> void:
	var session := (Engine.get_main_loop() as SceneTree).root.get_node("Session") as SessionState
	var previous_path: String = session.graphics._path
	var previous_blur: int = session.graphics.motion_blur
	var file := "user://test-card-blur-%s.cfg" % Time.get_ticks_usec()
	session.graphics._path = file
	session.graphics.set_motion_blur(35)
	var card := preload("res://core/settings/graphics_card.gd").new()
	(Engine.get_main_loop() as SceneTree).root.add_child(card)
	var slider := card.find_child("MotionBlurSlider", true, false) as HSlider
	var label := card.find_child("MotionBlurLabel", true, false) as Label
	check(slider != null and label != null, "motion blur slider and label exist in Graphics settings")
	if slider and label:
		check(int(slider.value) == 35 and label.text == "Motion blur    35%", "initial motion blur label")
		slider.value = 0
		check(session.graphics.motion_blur == 0 and label.text == "Motion blur    Off", "setting 0 disables motion blur")
		slider.value = 60
		check(session.graphics.motion_blur == 60 and label.text == "Motion blur    60%", "slider updates motion blur")
		var reloaded := Presets.new(file)
		check(reloaded.motion_blur == 60, "slider change persists to settings file")
	card.free()
	session.graphics._path = previous_path
	session.graphics.set_motion_blur(previous_blur)
	DirAccess.remove_absolute(file)


func test_settings_card_applies_the_scale_on_release_and_resets_with_the_preset() -> void:
	var session := (Engine.get_main_loop() as SceneTree).root.get_node("Session") as SessionState
	var previous := session.graphics
	var file := "user://test-card-scale-%s.cfg" % Time.get_ticks_usec()
	var graphics := CountedSaves.new(file)
	session.graphics = graphics
	graphics.select("ultra")
	graphics.set_render_scale(130)
	graphics.save()
	var view := SubViewport.new()
	view.size = Vector2i(800, 800)
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var card := preload("res://core/settings/graphics_card.gd").new()
	view.add_child(card)
	for box: Node in card.find_children("*", "Container", true, false):
		box.notification(Container.NOTIFICATION_SORT_CHILDREN)
	var slider := card.find_child("RenderScaleSlider", true, false) as HSlider
	var label := card.find_child("RenderScaleLabel", true, false) as Label
	check(int(slider.value) == 130 and label.text == "Render resolution    130%", "show the saved value")
	check(slider.min_value == 50 and slider.max_value == 150 and slider.step == 1, "50% to 150% in steps of 1")
	var applies: Array[String] = []
	graphics.applied.connect(func(preset: String) -> void: applies.append(preset))
	var agree := func(percent: int, saves: int, step: String) -> void:
		check(int(slider.value) == percent and label.text == "Render resolution    %d%%" % percent, step + " shows its value")
		check(is_equal_approx(view.scaling_3d_scale, percent / 100.0), step + " scales the picture")
		check(Presets.new(file).render_scale == percent and graphics.saves == saves, step + " saves once")

	graphics.saves = 0
	_mouse(view, slider, 0.5, MOUSE_BUTTON_LEFT, true)
	_mouse(view, slider, 0.3)
	_mouse(view, slider, 0.2)
	var shown := int(slider.value)
	check(shown < 80 and label.text == "Render resolution    %d%%" % shown, "a drag moves the label")
	check(is_equal_approx(view.scaling_3d_scale, 1.3) and graphics.saves == 0, "a drag leaves the picture and the file alone")
	_mouse(view, slider, 0.2, MOUSE_BUTTON_LEFT, false)
	agree.call(shown, 1, "release")
	_mouse(view, slider, 0.9, MOUSE_BUTTON_LEFT, true)
	check(graphics.saves == 1, "a click on the track waits for release")
	_mouse(view, slider, 0.9, MOUSE_BUTTON_LEFT, false)
	shown = int(slider.value)
	check(shown > 130, "a click on the track jumps there")
	agree.call(shown, 2, "click")
	_mouse(view, slider, 0.9, MOUSE_BUTTON_WHEEL_DOWN, true)
	agree.call(shown - 1, 3, "wheel")
	slider.grab_focus()
	_press(view, KEY_LEFT)
	agree.call(shown - 2, 4, "keyboard")

	# Godot ends the drag itself on Esc, but not when code hides the card after a handled event.
	for hide: Callable in [_press.bind(view, KEY_ESCAPE), card.hide]:
		graphics.saves = 0
		_mouse(view, slider, 0.5, MOUSE_BUTTON_LEFT, true)
		_mouse(view, slider, 0.3)
		shown = int(slider.value)
		hide.call()
		check(not card.visible, "the card closes mid-drag")
		agree.call(shown, 1, "hiding mid-drag")
		card.show()
		slider.value = shown + 1
		agree.call(shown + 1, 2, "a step after hiding mid-drag")
	check(applies.is_empty(), "the slider never runs the full apply")
	graphics.select("ultra")
	card.hide()
	card.show()
	check(graphics.render_scale == 100, "hiding without a drag never brings back an old slider value")

	var picker := card.find_children("*", "OptionButton", true, false)[0] as OptionButton
	for preset: String in ["ultra", "low"]:
		slider.value = 64
		var index := Presets.ROWS.keys().find(preset)
		picker.get_popup().index_pressed.emit(index)
		var start := roundi(SCALES[preset] * 100)
		check(picker.selected == index and int(slider.value) == start and label.text == "Render resolution    %d%%" % start,
			"picking %s shows its start, even if already selected" % preset)
	view.free()
	session.graphics = previous
	DirAccess.remove_absolute(file)


func _press(view: Viewport, code: Key) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = true
	view.push_input(key, true)


# Without a button this moves the mouse with the left button held.
func _mouse(view: Viewport, slider: HSlider, ratio: float, button := MOUSE_BUTTON_NONE, pressed := false) -> void:
	var event: InputEventMouse = InputEventMouseButton.new() if button else InputEventMouseMotion.new()
	if button:
		event.set("button_index", button)
		event.set("pressed", pressed)
	else:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT
	event.position = slider.get_global_rect().position + slider.size * Vector2(ratio, 0.5)
	event.global_position = event.position
	view.push_input(event, true)


class CountedSaves extends Presets:
	var saves := 0

	func save() -> Error:
		saves += 1
		return super()
