extends Node

const District = preload("res://decor/district/district.gd")
const Pendant = preload("res://worlds/shared/pendant.gd")
const SessionState = preload("res://core/session.gd")
const TimeOfDay = preload("res://worlds/shared/time_of_day.gd")
const Weather = preload("res://worlds/shared/weather.gd")
const WindowReflection = preload("window_reflection.gd")
const DAY := preload("day.lmbake")

var clock := TimeOfDay.new()
var weather := Weather.new(randi())
var _interior := preload("interior.gd").new()
var _sun := DirectionalLight3D.new()
var _sky := ShaderMaterial.new()
var _drops := ShaderMaterial.new()
var _lights: Dictionary[Light3D, float] = {}
var _emitters: Dictionary[StandardMaterial3D, StandardMaterial3D] = {}
var _strip: StandardMaterial3D
var _state: StringName
var _exposure: float
var _blending_probes := false
var _initialized := false
var _last_hour := -1.0
var _last_rain := -1.0
var _last_cloud := -1.0
var _last_flash := -1.0
var _last_still := false
var _last_reduce_flashes := false
var _last_house := -1.0
var _cutaway := 0.0
var _last_daylight := -1.0
var _last_sun_dir := Vector3.ZERO
var _last_sun_energy := -1.0
var _last_sun_color := Color.TRANSPARENT
var _last_bounce := -1.0
var _last_bake: LightmapGIData
var _last_rain_overlay := false
@onready var _session := get_node("/root/Session") as SessionState
@onready var _district := $"../District" as District
@onready var _room := $"../WorldEnvironment" as WorldEnvironment
@onready var _gi := $"../NightGI" as LightmapGI
@onready var _night := _gi.light_data
@onready var _guard := $"../Studio/Balcony/Balustrade" as MeshInstance3D
@onready var _glass := $"../Studio/Panorama" as MeshInstance3D


func _ready() -> void:
	name = "Atmosphere"
	_exposure = _room.camera_attributes.exposure_multiplier
	_room.environment = _room.environment.duplicate() as Environment
	_room.camera_attributes = _room.camera_attributes.duplicate() as CameraAttributes
	_sky.shader = preload("sky.gdshader")
	_room.environment.sky = Sky.new()
	_room.environment.sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	_room.environment.sky.sky_material = _sky
	_drops.shader = preload("rain.gdshader")
	_drops.render_priority = 1
	for light: Light3D in get_parent().find_children("*", "Light3D", true, false):
		if light.visible:
			_lights[light] = light.light_energy
	for item: MeshInstance3D in get_parent().find_children("*", "MeshInstance3D", true, false):
		for i in item.mesh.get_surface_count():
			var material := item.get_active_material(i) as StandardMaterial3D
			if material and material.emission_enabled and material.resource_name in ["lamp", "halo", "Silk"]:
				if not _emitters.has(material):
					_emitters[material] = material.duplicate() as StandardMaterial3D
				item.set_surface_override_material(i, _emitters[material])
	# The neutral strip shares its finish with the cab and oculus. Claimed
	# desks draw a separate status halo over it, even at the pulse minimum.
	_strip = _interior.local_diffuser($"../Studio/Lamps" as MeshInstance3D)
	# Keep independent diffusers and all-day fills out of the house circuit.
	add_child(_interior)
	_interior.furnish(get_parent())
	_sun.light_bake_mode = Light3D.BAKE_DYNAMIC
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	_sun.directional_shadow_split_1 = 0.3
	_sun.directional_shadow_max_distance = 26.0
	# The smoked pane shares its layer with the bronze posts on Studio/Pause.
	_sun.shadow_caster_mask = 3 | WindowReflection.WEST_FRAME_LAYER | WindowReflection.GLASS_LAYER
	add_child(_sun)
	_session.graphics.applied.connect(_apply_graphics)
	_apply_graphics(_session.graphics.preset)
	_process(0)


func _apply_graphics(preset: String) -> void:
	_interior.apply_graphics(preset)
	_sun.light_angular_distance = 0.5 if preset == "ultra" else 0.0
	var low := preset == "low"
	if low:
		_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		_sun.directional_shadow_max_distance = 18.0
	elif preset == "ultra":
		_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		_sun.directional_shadow_max_distance = 42.0
	else:
		_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		_sun.directional_shadow_max_distance = 26.0
	_drops.set_shader_parameter(&"low_detail", low)


func capture(hour: float, state: StringName, still: bool) -> void:
	set_process(false)
	_initialized = false
	clock.set_override(hour)
	weather.reduce_flashes = false
	weather.set_state(state, 0)
	_apply(still)


func dusk(t: float) -> void:
	clock.set_override(TimeOfDay.DUSK + (t - 0.5) * TimeOfDay.FADE_SECONDS / 3600.0)
	_apply(false)


func _process(delta: float) -> void:
	clock.sync()
	weather.reduce_flashes = _session.graphics.reduce_flashes
	if _state != _session.graphics.weather:
		weather.set_state(_session.graphics.weather, 0 if _state.is_empty() else 12)
		_state = _session.graphics.weather
	weather.advance(delta)
	_apply(_session.reduced_motion)


func _apply(still: bool) -> void:
	var force := not _initialized
	_initialized = true
	if force or absf(clock.hour - _last_hour) > 0.0005:
		_last_hour = clock.hour
		_district.set_hour(clock.hour)
	var rain_changed := force or absf(weather.rain - _last_rain) > 0.0005
	var cloud_changed := force or absf(weather.cloud - _last_cloud) > 0.0005
	var flash_changed := force or absf(weather.flash - _last_flash) > 0.0005
	var flashes_flag_changed := force or weather.reduce_flashes != _last_reduce_flashes
	var still_changed := force or still != _last_still
	var sun_dir := clock.sun if clock.night else -clock.sun
	var sun_moved := force or sun_dir.distance_squared_to(_last_sun_dir) > 0.000001
	var daylight_changed := force or absf(clock.daylight - _last_daylight) > 0.0005
	if rain_changed:
		_last_rain = weather.rain
		_district.set_rain(weather.rain)
		_drops.set_shader_parameter(&"rain", weather.rain)
		var show_rain := weather.rain > 0.0
		if force or show_rain != _last_rain_overlay:
			_last_rain_overlay = show_rain
			_glass.material_overlay = _drops if show_rain else null
			_guard.material_overlay = _glass.material_overlay
	if flashes_flag_changed:
		_last_reduce_flashes = weather.reduce_flashes
		_drops.set_shader_parameter(&"glint", 0.18 if weather.reduce_flashes else 0.8)
	if still_changed:
		_last_still = still
		_district.set_reduced_motion(still)
		_drops.set_shader_parameter(&"still", still)
	if sun_moved or cloud_changed or flashes_flag_changed:
		_district.set_sky(clock.sun, weather.cloud, weather.reduce_flashes)
	if sun_moved or daylight_changed or cloud_changed or flash_changed:
		_last_cloud = weather.cloud
		_last_flash = weather.flash
		_sky.set_shader_parameter(&"sun", clock.sun)
		_sky.set_shader_parameter(&"daylight", clock.daylight)
		_sky.set_shader_parameter(&"cloud", weather.cloud)
		_sky.set_shader_parameter(&"flash", weather.flash)
	var target_exposure := _exposure * clock.exposure
	if force or absf(_room.camera_attributes.exposure_multiplier - target_exposure) > 0.0005:
		_room.camera_attributes.exposure_multiplier = target_exposure
	if daylight_changed:
		_last_daylight = clock.daylight
		_room.environment.ambient_light_energy = 0.34 + 0.52 * clock.daylight
	if sun_moved:
		_last_sun_dir = sun_dir
		_sun.look_at(sun_dir)
	var sun_color := Color("97b9ff") if clock.night else Color("ffab72").lerp(Color("fff5e5"), clock.daylight)
	if force or not sun_color.is_equal_approx(_last_sun_color):
		_last_sun_color = sun_color
		_sun.light_color = sun_color
	_light_room(force)
	_update_bounce()


# Removing the roof exposes every desk to direct sun. Keep the local pools
# legible and continue tracking the live weather underneath the cutaway.
func cutaway(amount: float) -> void:
	_cutaway = amount
	_light_room(false)


func _light_room(force: bool) -> void:
	var direct := 0.05 * smoothstep(0, 0.25, -clock.sun.y) if clock.night else 1.85 * smoothstep(0, 0.28, clock.sun.y)
	var sun_energy := direct * (1 - weather.cloud * 0.94) * lerpf(1, 0.15, _cutaway)
	if force or absf(sun_energy - _last_sun_energy) > 0.0005:
		_last_sun_energy = sun_energy
		_sun.light_energy = sun_energy
		_sun.visible = sun_energy > 0.001
	# At night the 0.05-energy moonlight is overshadowed by the Moon SpotLight3D;
	# skipping 2-split directional shadow passes at night saves ~0.5 ms GPU.
	var want_sun_shadow := not clock.night and sun_energy > 0.06
	if force or _sun.shadow_enabled != want_sun_shadow:
		_sun.shadow_enabled = want_sun_shadow
	_interior.illuminate(clock.daylight, weather.cloud, weather.rain, clock.house, _cutaway)
	var house := lerpf(clock.house, 1, _cutaway)
	if force or absf(house - _last_house) > 0.0005:
		_last_house = house
		var lit := house > 0.001
		for light: Light3D in _lights:
			# Desk pendants scale themselves so a status cue survives daylight.
			if light is Pendant:
				(light as Pendant).house = house
				continue
			light.light_energy = _lights[light] * house
			# Hide off room lights so Forward+ skips them entirely during daytime,
			# while leaving the desk Bulb visible so DeskCues can pulse it anytime.
			if light.name != &"Bulb":
				light.visible = lit
		for lamp: StandardMaterial3D in _emitters:
			_emitters[lamp].emission_energy_multiplier = lamp.emission_energy_multiplier * house
		_strip.emission_energy_multiplier = 0.2 * house


func _update_bounce() -> void:
	# Dynamic props use probes, not the atlas. Ease their change across the dip.
	_blend_probes(clock.house > 0 and clock.house < 1)
	var bake := _night if clock.night else DAY
	if _gi.light_data != bake:
		_gi.shadowmask_mode = LightmapGIData.SHADOWMASK_MODE_NONE if clock.night else LightmapGIData.SHADOWMASK_MODE_OVERLAY
		_gi.light_data = bake
	# Both maps were baked at unit exposure. Fade indirect light near the swap.
	var bounce := 1.0 if clock.night else 0.35 + 0.65 * clock.daylight
	bounce *= lerpf(0.0004, 1.0, smoothstep(0, 1, absf(2 * clock.house - 1)))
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
		RenderingServer.lightmap_set_baked_exposure_normalization(bake.get_rid(), 1.0)
