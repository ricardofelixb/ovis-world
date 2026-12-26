extends Node

const Coastal = preload("res://decor/coastal/coastal.gd")
const Pendant = preload("res://worlds/shared/pendant.gd")
const SessionState = preload("res://core/session.gd")
const TimeOfDay = preload("res://worlds/shared/time_of_day.gd")
const Weather = preload("res://worlds/shared/weather.gd")
const DAY := preload("day.lmbake")
const ACCENT_LIGHTS: Array[StringName] = [
	&"Salon", &"DividerBooks", &"StudyBooks", &"Lounge", &"Board", &"ArrivalWest", &"ArrivalEast",
]
const FIRE_LIGHTS: Array[StringName] = [&"HearthFire"]
const NIGHT_MOON_DIR := Vector3(0.175, 0.195, -0.965)
const LIMESTONE_BOUNCE_PATCHES: Array[Vector3] = [
	Vector3(0.0, 0.04, -2.5),
	Vector3(0.0, 0.04, 2.5),
	Vector3(7.5, 0.04, -1.2),
	Vector3(14.0, 0.04, -1.2),
	Vector3(-7.5, 0.04, -1.2),
	Vector3(-15.5, 0.04, 0.0),
	Vector3(-23.6, 0.04, -0.8),
]

var clock := TimeOfDay.new()
var weather := Weather.new(randi())
var _sun := DirectionalLight3D.new()
var _sky := ShaderMaterial.new()
var _curtain_mat := ShaderMaterial.new()
var _lights: Dictionary[Light3D, float] = {}
var _floor_bounce: Array[SpotLight3D] = []
var _emitters: Dictionary[StandardMaterial3D, StandardMaterial3D] = {}
var _fire_mats: Array[ShaderMaterial] = []
var _pool_mat: ShaderMaterial
var _state: StringName
var _exposure: float
var _blending_probes := false
var _initialized := false
var _low_detail := false
var _last_hour := -1.0
var _last_rain := -1.0
var _last_cloud := -1.0
var _last_flash := -1.0
var _last_still := false
var _last_reduce_flashes := false
var _last_house := -1.0
var _last_moon := -1.0
var _last_accent := -1.0
var _cutaway := 0.0
var _last_daylight := -1.0
var _last_sun_dir := Vector3.ZERO
var _last_sun_energy := -1.0
var _last_sun_color := Color.TRANSPARENT
var _last_bounce := -1.0
var _last_bake: LightmapGIData
var _last_rain_curtain := false
var _flicker_time := 0.0

@onready var _session := get_node_or_null("/root/Session") as SessionState
@onready var _coastal := $"../Coastal" as Coastal
@onready var _room := $"../WorldEnvironment" as WorldEnvironment
@onready var _gi := $"../NightGI" as LightmapGI
@onready var _night := _gi.light_data
@onready var _rain_curtain := get_node_or_null("../RainCurtain") as MeshInstance3D


func _ready() -> void:
	name = "Atmosphere"
	_exposure = _room.camera_attributes.exposure_multiplier
	_room.environment = _room.environment.duplicate() as Environment
	_room.camera_attributes = _room.camera_attributes.duplicate() as CameraAttributes
	_sky.shader = preload("sky.gdshader")
	_sky.set_shader_parameter(&"moon_dir", NIGHT_MOON_DIR.normalized())
	_room.environment.sky = Sky.new()
	_room.environment.sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	_room.environment.sky.sky_material = _sky

	_curtain_mat.shader = preload("rain_curtain.gdshader")
	if _rain_curtain:
		_rain_curtain.material_override = _curtain_mat
		_rain_curtain.visible = false

	for light: Light3D in get_parent().find_children("*", "Light3D", true, false):
		if light.visible:
			_lights[light] = light.light_energy

	for item: MeshInstance3D in get_parent().find_children("*", "MeshInstance3D", true, false):
		if item.mesh == null:
			continue
		if item.material_override is ShaderMaterial:
			var sm := item.material_override as ShaderMaterial
			if sm.shader == preload("hearth_fire.gdshader") and not (sm in _fire_mats):
				_fire_mats.append(sm)
		for i in item.mesh.get_surface_count():
			var material := item.get_active_material(i) as StandardMaterial3D
			if material and material.emission_enabled and material.resource_name in ["lamp", "halo", "alabaster_glass", "ember"]:
				if not _emitters.has(material):
					_emitters[material] = material.duplicate() as StandardMaterial3D
				item.set_surface_override_material(i, _emitters[material])

	_sun.light_bake_mode = Light3D.BAKE_DYNAMIC
	_sun.shadow_enabled = true
	_sun.light_angular_distance = 0.0
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	_sun.directional_shadow_split_1 = 0.22
	_sun.directional_shadow_max_distance = 44.0
	_sun.directional_shadow_blend_splits = true
	_sun.shadow_bias = 0.03
	_sun.shadow_normal_bias = 1.2
	_sun.shadow_blur = 1.25
	# Cast shadows from villa architecture (layer 1), mascots (layer 2), and coastal cliffs/flora/vessels (layer 6).
	_sun.shadow_caster_mask = 1 | 2 | Coastal.COASTAL_LAYER
	add_child(_sun)

	# Upward-aimed warm sunlit limestone bounce cones illuminating shaded limewash arches
	# and cedar coffered ceilings without blowing out sunlit floor tiles or contact shadows.
	for patch: Vector3 in LIMESTONE_BOUNCE_PATCHES:
		var bounce_light := SpotLight3D.new()
		bounce_light.position = patch
		bounce_light.rotation_degrees.x = 90.0
		bounce_light.light_color = Color("fff2dd")
		bounce_light.light_cull_mask = 1
		bounce_light.light_bake_mode = Light3D.BAKE_DISABLED
		bounce_light.light_specular = 0.0
		bounce_light.light_volumetric_fog_energy = 0.0
		bounce_light.spot_range = 10.5
		bounce_light.spot_angle = 82.0
		bounce_light.spot_angle_attenuation = 0.72
		bounce_light.spot_attenuation = 0.35
		add_child(bounce_light)
		_floor_bounce.append(bounce_light)

	if get_parent().has_method(&"infinity_pool_material"):
		var mat_val: Variant = get_parent().call(&"infinity_pool_material")
		if mat_val is ShaderMaterial:
			_pool_mat = mat_val

	if _session:
		_session.graphics.applied.connect(_apply_graphics)
		_apply_graphics(_session.graphics.preset)
	else:
		_apply_graphics("high")
	_process(0.0)


func _apply_graphics(preset: String) -> void:
	_low_detail = preset == "low"
	_sun.light_angular_distance = 0.0
	_sun.shadow_bias = 0.03
	if _low_detail:
		_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		_sun.directional_shadow_max_distance = 24.0
		_sun.directional_shadow_blend_splits = false
		_sun.shadow_normal_bias = 1.2
		_sun.shadow_blur = 1.0
	elif preset == "ultra":
		_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		_sun.directional_shadow_max_distance = 56.0
		_sun.directional_shadow_split_1 = 0.12
		_sun.directional_shadow_split_2 = 0.28
		_sun.directional_shadow_split_3 = 0.56
		_sun.directional_shadow_blend_splits = true
		_sun.shadow_normal_bias = 1.15
		_sun.shadow_blur = 1.35
	else:
		_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		_sun.directional_shadow_max_distance = 44.0
		_sun.directional_shadow_split_1 = 0.22
		_sun.directional_shadow_blend_splits = true
		_sun.shadow_normal_bias = 1.2
		_sun.shadow_blur = 1.25
	_curtain_mat.set_shader_parameter(&"low_detail", _low_detail)
	_room.environment.volumetric_fog_enabled = not _low_detail


func capture(hour: float, state: StringName, still: bool) -> void:
	set_process(false)
	_initialized = false
	_flicker_time = 0.0
	clock.set_override(hour)
	weather.reduce_flashes = false
	weather.set_state(state, 0)
	_apply(still)


func dusk(t: float) -> void:
	clock.set_override(TimeOfDay.DUSK + (t - 0.5) * TimeOfDay.FADE_SECONDS / 3600.0)
	_apply(false)


func _process(delta: float) -> void:
	clock.sync()
	var still := false
	if _session:
		weather.reduce_flashes = _session.graphics.reduce_flashes
		if _state != _session.graphics.weather:
			weather.set_state(_session.graphics.weather, 0 if _state.is_empty() else 12)
			_state = _session.graphics.weather
		still = _session.reduced_motion
	weather.advance(delta)
	if not still:
		_flicker_time += delta
	_apply(still)


func _apply(still: bool) -> void:
	var force := not _initialized
	_initialized = true
	var hour_changed := force or absf(clock.hour - _last_hour) > 0.0005
	if hour_changed:
		_last_hour = clock.hour
	var rain_changed := force or absf(weather.rain - _last_rain) > 0.0005
	var cloud_changed := force or absf(weather.cloud - _last_cloud) > 0.0005
	var flash_changed := force or absf(weather.flash - _last_flash) > 0.0005
	var flashes_flag_changed := force or weather.reduce_flashes != _last_reduce_flashes
	var still_changed := force or still != _last_still

	# Mediterranean latitude (~37 deg N): crisp diagonal morning/afternoon sunbeams slicing
	# under the honey-cedar pergola beams onto the honed limestone floor and terracotta runner.
	var med_sun := Vector3(clock.sun.x, clock.sun.y * 0.56, clock.sun.z).normalized() if not clock.night else clock.sun
	var moon_dir := NIGHT_MOON_DIR.normalized()
	var sun_dir := -moon_dir if clock.night else -med_sun
	var sun_moved := force or sun_dir.distance_squared_to(_last_sun_dir) > 0.000001
	var daylight_changed := force or absf(clock.daylight - _last_daylight) > 0.0005
	var dusk_weight := 4.0 * clock.daylight * (1.0 - clock.daylight) * (1.0 - maxf(weather.cloud, weather.rain))

	var rain_level := clampf(weather.rain * 0.92 + weather.cloud * 0.10, 0.0, 1.0)
	if weather.rain <= 0.005 and weather.cloud <= 0.05:
		rain_level = 0.0

	if rain_changed:
		_last_rain = weather.rain
		_curtain_mat.set_shader_parameter(&"rain", weather.rain)
	_update_rain_curtain(force)
	if flashes_flag_changed:
		_last_reduce_flashes = weather.reduce_flashes
		_curtain_mat.set_shader_parameter(&"glint", 0.22 if weather.reduce_flashes else 0.72)
	if still_changed:
		_last_still = still
		_curtain_mat.set_shader_parameter(&"still", still)
		_sky.set_shader_parameter(&"still", still)
		_coastal.set_reduced_motion(still)
		if _pool_mat:
			_pool_mat.set_shader_parameter(&"still", still)
		for fmat: ShaderMaterial in _fire_mats:
			fmat.set_shader_parameter(&"still", still)

	var elev := smoothstep(0.06, 0.56, clock.sun.y)
	var sun_color := Color("7fa6e8") if clock.night else Color("ff8a4c").lerp(Color("ffe0be"), smoothstep(0.0, 0.50, elev)).lerp(Color("fffaf2"), smoothstep(0.45, 1.0, elev))
	var fog_night := Color(0.030, 0.064, 0.142)
	var fog_day := Color(0.83, 0.89, 0.94)
	var fog_dusk := Color(0.92, 0.60, 0.48)
	var fog_col := fog_night.lerp(fog_day.lerp(fog_dusk, dusk_weight * 0.78), clock.daylight)
	fog_col = fog_col.lerp(Color(0.58, 0.65, 0.73), maxf(weather.cloud, weather.rain) * 0.42)
	var sky_night := Color(0.016, 0.040, 0.102)
	var sky_day := Color(0.36, 0.64, 0.92)
	var sky_dusk := Color(0.62, 0.40, 0.58)
	var sky_tint := sky_night.lerp(sky_day.lerp(sky_dusk, dusk_weight * 0.72), clock.daylight)

	if hour_changed or rain_changed or still_changed or sun_moved or cloud_changed:
		_coastal.set_rain(rain_level)
		# Align night ocean moon shimmer direction with the sky's crisp silver crescent moon.
		var coastal_light_dir := moon_dir if clock.daylight < 0.25 else med_sun
		_coastal.set_atmosphere(clock.daylight, coastal_light_dir, sun_color, fog_col, sky_tint)
		if _pool_mat:
			_pool_mat.set_shader_parameter(&"daylight", clock.daylight)
			_pool_mat.set_shader_parameter(&"golden_hour", dusk_weight)
			_pool_mat.set_shader_parameter(&"rain_amount", rain_level)
			_pool_mat.set_shader_parameter(&"sun_direction", med_sun)
			_pool_mat.set_shader_parameter(&"moon_direction", moon_dir)
			_pool_mat.set_shader_parameter(&"sun_color", Vector3(sun_color.r, sun_color.g, sun_color.b))
			_pool_mat.set_shader_parameter(&"sky_tint", Vector3(sky_tint.r, sky_tint.g, sky_tint.b))
			_pool_mat.set_shader_parameter(&"fog_color", Vector3(fog_col.r, fog_col.g, fog_col.b))

	if sun_moved or daylight_changed or cloud_changed or flash_changed:
		_last_cloud = weather.cloud
		_last_flash = weather.flash
		_sky.set_shader_parameter(&"sun", clock.sun)
		_sky.set_shader_parameter(&"moon_dir", moon_dir)
		_sky.set_shader_parameter(&"daylight", clock.daylight)
		_sky.set_shader_parameter(&"cloud", weather.cloud)
		_sky.set_shader_parameter(&"flash", weather.flash)
		_curtain_mat.set_shader_parameter(&"daylight", clock.daylight)
		_curtain_mat.set_shader_parameter(&"dusk", dusk_weight)

	var target_exposure := _exposure * clock.exposure
	if force or absf(_room.camera_attributes.exposure_multiplier - target_exposure) > 0.0005:
		_room.camera_attributes.exposure_multiplier = target_exposure

	if daylight_changed or rain_changed or cloud_changed:
		_last_daylight = clock.daylight
		var night_amb := Color(0.16, 0.165, 0.22)
		var day_amb := Color(0.88, 0.90, 0.94)
		var dusk_amb := Color(0.96, 0.68, 0.52)
		var amb := night_amb.lerp(day_amb.lerp(dusk_amb, dusk_weight * 0.70), clock.daylight)
		amb = amb.lerp(Color(0.64, 0.70, 0.78), maxf(weather.cloud, weather.rain) * 0.36)
		_room.environment.ambient_light_color = amb
		_room.environment.ambient_light_energy = 0.085 + 0.31 * clock.daylight * (1.0 - 0.16 * weather.cloud)
		_room.environment.fog_light_color = fog_col
		_room.environment.fog_density = lerpf(0.22, 0.34, clock.daylight) + 0.14 * weather.rain + 0.08 * weather.cloud
		_room.environment.volumetric_fog_albedo = fog_col
		var base_density := lerpf(0.0008, 0.0007, clock.daylight)
		_room.environment.volumetric_fog_density = base_density + 0.0040 * weather.rain + 0.0014 * weather.cloud

	if sun_moved:
		_last_sun_dir = sun_dir
		_sun.look_at(sun_dir)

	if force or not sun_color.is_equal_approx(_last_sun_color):
		_last_sun_color = sun_color
		_sun.light_color = sun_color

	_light_room(force, still)
	_update_bounce()


func cutaway(amount: float) -> void:
	_cutaway = amount
	_update_rain_curtain(false)
	_light_room(false, _last_still)


func _update_rain_curtain(force: bool) -> void:
	var show_rain := weather.rain > 0.005 and _cutaway < 0.99
	if force or show_rain != _last_rain_curtain:
		_last_rain_curtain = show_rain
		if _rain_curtain:
			_rain_curtain.visible = show_rain
	if _rain_curtain and show_rain:
		_rain_curtain.transparency = _cutaway


func _light_room(force: bool, still: bool) -> void:
	var direct := 0.12 * smoothstep(0.0, 0.25, -clock.sun.y) if clock.night else 3.30 * smoothstep(0.0, 0.24, clock.sun.y)
	var sun_energy := direct * (1.0 - weather.cloud * 0.80) * lerpf(1.0, 0.22, _cutaway)
	if force or absf(sun_energy - _last_sun_energy) > 0.0005:
		_last_sun_energy = sun_energy
		_sun.light_energy = sun_energy
		_sun.visible = sun_energy > 0.001
	var want_sun_shadow := not clock.night and sun_energy > 0.06
	if force or _sun.shadow_enabled != want_sun_shadow:
		_sun.shadow_enabled = want_sun_shadow

	var floor_return := 0.58 * smoothstep(0.35, 1.0, clock.daylight) * (1.0 - 0.55 * weather.cloud) * (1.0 - 0.55 * _cutaway)
	for fill: SpotLight3D in _floor_bounce:
		fill.light_energy = floor_return
		fill.visible = floor_return > 0.001

	var house := lerpf(clock.house, 1.0, _cutaway)
	var overcast_lift := (1.0 - house) * (0.20 * weather.cloud + 0.30 * weather.rain)
	var warm_level := clampf(house + overcast_lift, 0.0, 1.0)
	var accent_level := clampf(lerpf(0.28 + 0.30 * maxf(weather.cloud, weather.rain), 1.0, house), 0.0, 1.0)
	var moon_level := house * (1.0 - weather.cloud * 0.85) * (1.0 - _cutaway)

	var update_house := force or absf(warm_level - _last_house) > 0.0005
	var update_moon := force or absf(moon_level - _last_moon) > 0.0005
	var update_accent := force or absf(accent_level - _last_accent) > 0.0005
	if update_house:
		_last_house = warm_level
	if update_moon:
		_last_moon = moon_level
	if update_accent:
		_last_accent = accent_level

	# Cycladic olive-wood hearth glows softly by day and warmly at sunset/night (extinguished in cutaway).
	var fire_base := lerpf(0.62, 1.06, warm_level) * (1.0 - _cutaway)
	var flicker_h := 1.0 if still else (1.0 + 0.070 * sin(_flicker_time * 7.6) + 0.042 * sin(_flicker_time * 13.1 + 1.3))
	var fire_vis := fire_base > 0.005

	for fmat: ShaderMaterial in _fire_mats:
		fmat.set_shader_parameter(&"intensity", lerpf(0.68, 0.96, warm_level) * (1.0 - _cutaway))

	var lit := warm_level > 0.001
	for light: Light3D in _lights:
		if light.name in FIRE_LIGHTS:
			light.light_energy = _lights[light] * fire_base * flicker_h
			light.visible = fire_vis
			continue
		if not (update_house or update_moon or update_accent):
			continue
		if light is Pendant:
			if update_house:
				(light as Pendant).house = warm_level
			continue
		if light.name == &"Moon":
			if update_moon:
				light.light_energy = _lights[light] * moon_level
				light.visible = moon_level > 0.001
			continue
		if light.name in ACCENT_LIGHTS:
			if update_accent:
				light.light_energy = _lights[light] * accent_level
				light.visible = accent_level > 0.001
			continue
		if update_house:
			light.light_energy = _lights[light] * warm_level
			if light.name != &"Bulb":
				light.visible = lit

	if update_house:
		if _pool_mat:
			_pool_mat.set_shader_parameter(&"lantern_glow", warm_level)
		# Frosted alabaster globes glow softly at night while linear beam strips stay warm 2700K & restrained.
		for lamp: StandardMaterial3D in _emitters:
			var day_floor := 0.04
			var night_top := 0.24
			if lamp.resource_name == "alabaster_glass":
				day_floor = 0.26
				night_top = 1.08
			elif lamp.resource_name == "ember":
				day_floor = 0.72
				night_top = 1.15
			elif lamp.resource_name == "halo":
				day_floor = 0.14
				night_top = 0.56
			var mult := lerpf(day_floor, night_top, warm_level)
			if lamp.resource_name in ["lamp", "halo"]:
				_emitters[lamp].emission = lamp.emission.lerp(Color(1.0, 0.74, 0.42), warm_level * 0.65)
			_emitters[lamp].emission_energy_multiplier = lamp.emission_energy_multiplier * mult


func _update_bounce() -> void:
	if _night == null:
		return
	_blend_probes(clock.house > 0.0 and clock.house < 1.0)
	var bake := _night if clock.night else DAY
	if _gi.light_data != bake:
		_gi.shadowmask_mode = LightmapGIData.SHADOWMASK_MODE_NONE if clock.night else LightmapGIData.SHADOWMASK_MODE_OVERLAY
		_gi.light_data = bake
	var bounce := 0.72 if clock.night else 0.46 + 0.44 * clock.daylight
	bounce *= lerpf(0.0004, 1.0, smoothstep(0.0, 1.0, absf(2.0 * clock.house - 1.0)))
	if bake != _last_bake or absf(bounce - _last_bounce) > 0.0005:
		_last_bake = bake
		_last_bounce = bounce
		RenderingServer.lightmap_set_baked_exposure_normalization(bake.get_rid(), 1.0 / bounce)


func _blend_probes(active: bool) -> void:
	if active != _blending_probes:
		_blending_probes = active
		var speed: float = ProjectSettings.get_setting("rendering/lightmapping/probe_capture/update_speed")
		RenderingServer.lightmap_set_probe_capture_update_speed(1.0 if active else speed)


func _exit_tree() -> void:
	if _session and _session.graphics.applied.is_connected(_apply_graphics):
		_session.graphics.applied.disconnect(_apply_graphics)
	_blend_probes(false)
	for bake: LightmapGIData in [_night, DAY]:
		if bake:
			RenderingServer.lightmap_set_baked_exposure_normalization(bake.get_rid(), 1.0)
