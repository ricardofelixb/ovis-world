extends "res://tests/case.gd"

const Presets = preload("res://core/settings/presets.gd")
const SessionState = preload("res://core/session.gd")
const SCALES: Dictionary[String, float] = {"low": 0.77, "medium": 1.0, "high": 1.0, "ultra": 1.5}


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
	var shared: Script = Presets
	for settings: Presets in [high, ultra, high]:
		settings.apply(view, null)
		var expected: int = Presets.ROWS[settings.preset].shadow_q
		check(is_same(shared.get(&"_shadow_quality"), expected), settings.preset + " sets the global filter")
	view.free()


func test_ultra_limits_supersampling_on_live_resize() -> void:
	var graphics := Presets.new()
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	view.size = Vector2i(2560, 1440)
	view.use_taa = true
	graphics.select("ultra")
	graphics.apply(view, null)
	check(not view.use_taa and view.scaling_3d_mode == Viewport.SCALING_3D_MODE_BILINEAR, "spatial resolve only")
	check(view.scaling_3d_scale == 1.5 and view.msaa_3d == Viewport.MSAA_4X, "1440p renders at 4K")
	graphics.apply(view, null)
	view.size = Vector2i(3440, 1440)
	var pixels := view.size.x * view.size.y * pow(view.scaling_3d_scale, 2)
	check(is_equal_approx(pixels, 3840.0 * 2160), "ultrawide stays within the 4K pixel budget")
	view.size = Vector2i(3840, 2160)
	check(view.scaling_3d_scale == 1.0 and view.msaa_3d == Viewport.MSAA_8X, "4K retains native Ultra")
	view.size = Vector2i(5120, 2880)
	check(view.scaling_3d_scale == 1.0, "never undersample larger displays")
	view.size = Vector2i(1920, 1080)
	check(view.scaling_3d_scale == 1.5 and view.msaa_3d == Viewport.MSAA_4X, "restore supersampling")
	graphics.select("low")
	graphics.apply(view, null)
	view.size = Vector2i(3840, 2160)
	check(is_equal_approx(view.scaling_3d_scale, 0.77) and view.msaa_3d == Viewport.MSAA_2X, "resize respects Low")
	view.free()


func test_spatial_scaling_across_focus_changes() -> void:
	var session := preload("res://core/session.gd").new()
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	view.add_child(session)
	var desk := Node3D.new()
	view.add_child(desk)
	var monitor := MeshInstance3D.new()
	monitor.name = "monitor_surface"
	desk.add_child(monitor)
	var graphics := session.graphics
	graphics.select("low")
	graphics.apply(view, null)
	session.focus("unmounted")
	check(view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR, "walking on Low uses spatial FSR")
	session.desk_for_agent = func(_key: String) -> Node3D: return desk
	session.focus("lead")
	check(view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR, "focused desk on Low keeps spatial FSR")
	for preset: String in SCALES:
		graphics.select(preset)
		graphics.apply(view, null)
		var mode := Viewport.SCALING_3D_MODE_FSR if preset == "low" else Viewport.SCALING_3D_MODE_BILINEAR
		check(view.scaling_3d_mode == mode, "reapply while focused: " + preset)
		check(is_equal_approx(view.scaling_3d_scale, SCALES[preset]) and not view.use_taa, "focused scale: " + preset)
	check(session.terminal_view.disable_3d and session.terminal_view.scaling_3d_scale == 1.0, "native terminal")
	session.depart()
	check(view.scaling_3d_scale == 1.5, "leaving a desk keeps Ultra buffers")
	session.focus("lead")
	check(view.scaling_3d_scale == 1.5, "entering a desk keeps Ultra buffers")
	session.link.state = session.Link.State.RECONNECTING
	check(view.scaling_3d_scale == 1.5, "disconnect keeps Ultra buffers")
	session.focus("lead")
	graphics.select("low")
	graphics.apply(view, null)
	check(is_equal_approx(view.scaling_3d_scale, 0.77), "switching back to Low while focused")
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR, "blur keeps spatial scaling")
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	check(view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR, "return changes no scaling")
	session.link.state = session.Link.State.STOPPED
	check(view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR, "lost watch keeps spatial scaling")
	session.focus("lead")
	session.focus("helper")
	check(view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR, "helper on the same monitor")
	session.depart()
	check(view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR, "walking keeps spatial scaling")
	session.focus("lead")
	desk.free()
	check(view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR, "world teardown keeps spatial scaling")
	view.free()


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
