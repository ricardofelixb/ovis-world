extends "res://tests/case.gd"

const Presets = preload("res://core/settings/presets.gd")


func test_live_presets_and_saved_overrides() -> void:
	var file := "user://test-graphics-%s.cfg" % Time.get_ticks_usec()
	var settings := Presets.new(file)
	var view := SubViewport.new()
	var room := Environment.new()
	var samples: Dictionary[String, int] = {"low": 1, "medium": 2, "high": 2, "ultra": 3}
	for preset: String in samples:
		settings.select(preset)
		settings.apply(view, room)
		check(view.msaa_3d == samples[preset], preset + " MSAA")
		check(is_equal_approx(view.scaling_3d_scale, 0.77 if preset == "low" else 1.0), "scale")
		check((view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2) == (preset == "low"), "FSR2")
		var effects := preset in ["high", "ultra"]
		check(room.ssao_enabled == effects and room.ssil_enabled == effects and room.ssr_enabled == effects, "screen effects")
	settings.overrides.ssr = false
	check(settings.save() == OK, "save graphics preferences")
	var restored := Presets.new(file)
	restored.apply(view, room)
	check(restored.preset == "ultra" and room.ssil_enabled and not room.ssr_enabled, "restore override")
	restored.select("high")
	restored.apply(view, room)
	check(room.ssr_enabled, "selecting a preset clears overrides without editing its defaults")
	view.free()
	DirAccess.remove_absolute(file)
