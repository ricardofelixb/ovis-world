extends RefCounted

signal applied(preset: String)

const ROWS := {
	"low": {"msaa": Viewport.MSAA_2X, "atlas": 1024, "effects": false, "fog": 0.0,
		"glow": false, "glow_bicubic": false, "scale": 0.77, "mode": Viewport.SCALING_3D_MODE_FSR,
		"lod_threshold": 3.0, "aniso": Viewport.ANISOTROPY_2X,
		"shadow_q": RenderingServer.SHADOW_QUALITY_HARD, "ssr_steps": 16, "ssr_half": true,
		"ssao_q": RenderingServer.ENV_SSAO_QUALITY_VERY_LOW, "ssao_half": true,
		"ssao_detail": 0.5, "ssao_light": 0.0, "ss_fade_from": 14.0, "ss_fade_to": 22.0,
		"ssil_q": RenderingServer.ENV_SSIL_QUALITY_VERY_LOW,
		"ss_blur": 1, "fog_size": 32, "fog_depth": 32, "fog_filter": false,
		"fog_anisotropy": 0.2, "fog_length": 14.0},
	"medium": {"msaa": Viewport.MSAA_4X, "atlas": 2048, "effects": false, "fog": 0.005,
		"glow": true, "glow_bicubic": false, "scale": 1.0, "mode": Viewport.SCALING_3D_MODE_BILINEAR,
		"lod_threshold": 1.0, "aniso": Viewport.ANISOTROPY_4X,
		"shadow_q": RenderingServer.SHADOW_QUALITY_SOFT_LOW, "ssr_steps": 16, "ssr_half": true,
		"ssao_q": RenderingServer.ENV_SSAO_QUALITY_LOW, "ssao_half": true,
		"ssao_detail": 0.5, "ssao_light": 0.0, "ss_fade_from": 14.0, "ss_fade_to": 22.0,
		"ssil_q": RenderingServer.ENV_SSIL_QUALITY_VERY_LOW,
		"ss_blur": 1, "fog_size": 32, "fog_depth": 32, "fog_filter": false,
		"fog_anisotropy": 0.2, "fog_length": 14.0},
	"high": {"msaa": Viewport.MSAA_4X, "atlas": 2048, "effects": true, "fog": 0.01,
		"glow": true, "glow_bicubic": false, "scale": 1.0, "mode": Viewport.SCALING_3D_MODE_BILINEAR,
		"lod_threshold": 1.0, "aniso": Viewport.ANISOTROPY_4X,
		"shadow_q": RenderingServer.SHADOW_QUALITY_SOFT_LOW, "ssr_steps": 18, "ssr_half": true,
		"ssao_q": RenderingServer.ENV_SSAO_QUALITY_LOW, "ssao_half": true,
		"ssao_detail": 0.5, "ssao_light": 0.0, "ss_fade_from": 14.0, "ss_fade_to": 22.0,
		"ssil_q": RenderingServer.ENV_SSIL_QUALITY_VERY_LOW,
		"ss_blur": 1, "fog_size": 32, "fog_depth": 32, "fog_filter": false,
		"fog_anisotropy": 0.2, "fog_length": 14.0},
	"ultra": {"msaa": Viewport.MSAA_8X, "atlas": 4096, "effects": true, "fog": 0.02,
		"glow": true, "glow_bicubic": true, "scale": 1.0, "mode": Viewport.SCALING_3D_MODE_BILINEAR,
		"lod_threshold": 1.0, "aniso": Viewport.ANISOTROPY_16X,
		"shadow_q": RenderingServer.SHADOW_QUALITY_SOFT_HIGH, "ssr_steps": 64, "ssr_half": false,
		"ssao_q": RenderingServer.ENV_SSAO_QUALITY_HIGH, "ssao_half": false,
		"ssao_detail": 0.75, "ssao_light": 0.14, "ss_fade_from": 18.0, "ss_fade_to": 28.0,
		"ssil_q": RenderingServer.ENV_SSIL_QUALITY_MEDIUM,
		"ss_blur": 2, "fog_size": 96, "fog_depth": 96, "fog_filter": true,
		"fog_anisotropy": 0.55, "fog_length": 20.0},
}
const TOGGLES := {"ssao": "Ambient occlusion", "ssil": "Indirect lighting", "ssr": "Reflections", "glow": "Glow"}

const WEATHER := [&"live", &"clear", &"overcast", &"drizzle", &"rain"]
var weather := &"live"
var reduce_flashes := false
var preset := "high"
var overrides: Dictionary[String, bool] = {}
var _path: String
var _monitor: MeshInstance3D


func _init(path := "user://settings.cfg") -> void:
	_path = path
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return
	select(str(config.get_value("graphics", "preset", preset)))
	var sky := StringName(str(config.get_value("graphics", "weather", weather)))
	if sky in WEATHER:
		weather = sky
	reduce_flashes = config.get_value("graphics", "reduce_flashes", false) == true
	for key: String in TOGGLES:
		var value: Variant = config.get_value("graphics", key, "")
		if value is bool:
			overrides[key] = value


func select(value: String) -> void:
	if value in ROWS:
		preset = value
		overrides.clear()


func save() -> Error:
	var config := ConfigFile.new()
	var error := config.load(_path)
	if error not in [OK, ERR_FILE_NOT_FOUND]:
		return error
	config.set_value("graphics", "preset", preset)
	config.set_value("graphics", "weather", weather)
	config.set_value("graphics", "reduce_flashes", reduce_flashes)
	for key: String in TOGGLES:
		config.set_value("graphics", key, overrides.get(key))
	return config.save(_path)


func enabled(key: String) -> bool:
	var row: Dictionary = ROWS[preset]
	return overrides.get(key, row.glow if key == "glow" else row.effects)


func focus_monitor(monitor: MeshInstance3D = null) -> void:
	if monitor == _monitor:
		return
	var previous := _monitor.get_viewport() if _monitor else null
	if _monitor:
		_monitor.tree_exiting.disconnect(focus_monitor)
	_monitor = monitor
	if _monitor:
		_monitor.tree_exiting.connect(focus_monitor)
	var current := _monitor.get_viewport() if _monitor else null
	if previous != current:
		if previous:
			_apply_scaling_mode(previous)
		if current:
			_apply_scaling_mode(current)


func _apply_scaling_mode(view: Viewport) -> void:
	var mode: Viewport.Scaling3DMode = ROWS[preset].mode
	# Screen-space glyph changes have no motion vectors. Keep Low's scale but
	# use spatial FSR so erased cells never sample the previous frame.
	if mode == Viewport.SCALING_3D_MODE_FSR2 and _monitor and _monitor.get_viewport() == view:
		mode = Viewport.SCALING_3D_MODE_FSR
	if view.scaling_3d_mode != mode:
		view.scaling_3d_mode = mode


func apply(view: Viewport, room: Environment) -> void:
	var row: Dictionary = ROWS[preset]
	view.msaa_3d = row.msaa
	view.positional_shadow_atlas_size = row.atlas
	view.positional_shadow_atlas_quad_0 = Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_4
	view.positional_shadow_atlas_quad_1 = Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_4
	view.positional_shadow_atlas_quad_2 = Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_16
	view.positional_shadow_atlas_quad_3 = Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_16
	RenderingServer.directional_shadow_atlas_set_size(view.positional_shadow_atlas_size, true)
	var shadow_q: RenderingServer.ShadowQuality = row.shadow_q
	RenderingServer.positional_soft_shadow_filter_set_quality(shadow_q)
	RenderingServer.directional_soft_shadow_filter_set_quality(shadow_q)
	var ssao_q: RenderingServer.EnvironmentSSAOQuality = row.ssao_q
	var ssao_half: bool = row.ssao_half
	var ssil_q: RenderingServer.EnvironmentSSILQuality = row.ssil_q
	var ss_blur: int = row.ss_blur
	var ss_fade_from: float = row.ss_fade_from
	var ss_fade_to: float = row.ss_fade_to
	RenderingServer.environment_set_ssao_quality(ssao_q, ssao_half, 0.5, ss_blur, ss_fade_from, ss_fade_to)
	RenderingServer.environment_set_ssil_quality(ssil_q, true, 0.5, ss_blur, ss_fade_from, ss_fade_to)
	var ssr_half: bool = row.ssr_half
	RenderingServer.environment_set_ssr_half_size(ssr_half)
	var glow_bicubic: bool = row.glow_bicubic
	RenderingServer.environment_glow_set_use_bicubic_upscale(glow_bicubic)
	var fog_size: int = row.fog_size
	var fog_depth: int = row.fog_depth
	var fog_filter: bool = row.fog_filter
	RenderingServer.environment_set_volumetric_fog_volume_size(fog_size, fog_depth)
	RenderingServer.environment_set_volumetric_fog_filter_active(fog_filter)
	_apply_scaling_mode(view)
	view.scaling_3d_scale = row.scale
	view.mesh_lod_threshold = row.lod_threshold
	var aniso: Viewport.AnisotropicFiltering = row.aniso
	view.anisotropic_filtering_level = aniso
	if room:
		room.ssao_enabled = enabled("ssao")
		var ssao_detail: float = row.ssao_detail
		var ssao_light: float = row.ssao_light
		room.ssao_detail = ssao_detail
		room.ssao_light_affect = ssao_light
		room.ssil_enabled = enabled("ssil")
		room.ssr_enabled = enabled("ssr")
		var ssr_steps: int = row.ssr_steps
		room.ssr_max_steps = ssr_steps
		room.glow_enabled = enabled("glow")
		room.volumetric_fog_enabled = row.fog > 0.0
		room.volumetric_fog_density = row.fog
		var fog_anisotropy: float = row.fog_anisotropy
		var fog_length: float = row.fog_length
		room.volumetric_fog_anisotropy = fog_anisotropy
		room.volumetric_fog_length = fog_length
	applied.emit(preset)
