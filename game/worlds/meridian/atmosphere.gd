extends Node

const District = preload("res://decor/district/district.gd")
const SessionState = preload("res://core/session.gd")
const TimeOfDay = preload("time_of_day.gd")
const Weather = preload("weather.gd")
const DAY := preload("day.lmbake")

var clock := TimeOfDay.new()
var weather := Weather.new(randi())
var _sun := DirectionalLight3D.new()
var _sky := ShaderMaterial.new()
var _drops := ShaderMaterial.new()
var _lights: Dictionary[Light3D, float] = {}
var _emitters: Dictionary[StandardMaterial3D, StandardMaterial3D] = {}
var _state: StringName
var _exposure: float
var _blending_probes := false
@onready var _session := get_node("/root/Session") as SessionState
@onready var _district := $"../District" as District
@onready var _room := $"../WorldEnvironment" as WorldEnvironment
@onready var _gi := $"../NightGI" as LightmapGI
@onready var _night := _gi.light_data
@onready var _glass := $"../Studio/Panorama" as MeshInstance3D


func _ready() -> void:
	name = "Atmosphere"
	_exposure = _room.camera_attributes.exposure_multiplier
	_room.environment = _room.environment.duplicate() as Environment
	_room.camera_attributes = _room.camera_attributes.duplicate() as CameraAttributes
	_sky.shader = preload("sky.gdshader")
	_room.environment.sky = Sky.new()
	_room.environment.sky.sky_material = _sky
	_drops.shader = preload("rain.gdshader")
	_drops.render_priority = 1
	for light: Light3D in get_parent().find_children("*", "Light3D", true, false):
		_lights[light] = light.light_energy
	for item: MeshInstance3D in get_parent().find_children("*", "MeshInstance3D", true, false):
		for i in item.mesh.get_surface_count():
			var material := item.get_active_material(i) as StandardMaterial3D
			if material and material.emission_enabled and material.resource_name in ["lamp", "halo", "Silk"]:
				if not _emitters.has(material):
					_emitters[material] = material.duplicate() as StandardMaterial3D
				item.set_surface_override_material(i, _emitters[material])
	_sun.light_bake_mode = Light3D.BAKE_DYNAMIC
	_sun.shadow_enabled = true
	_sun.directional_shadow_max_distance = 38.0
	_sun.light_angular_distance = 1.5
	add_child(_sun)
	_process(0)


func capture(hour: float, state: StringName, still: bool) -> void:
	set_process(false)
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
	_district.set_hour(clock.hour)
	_district.set_rain(weather.rain)
	_district.set_sky(clock.sun, weather.cloud, weather.reduce_flashes)
	_district.set_reduced_motion(still)
	_drops.set_shader_parameter(&"rain", weather.rain)
	_drops.set_shader_parameter(&"glint", 0.18 if weather.reduce_flashes else 0.8)
	_drops.set_shader_parameter(&"still", still)
	_glass.material_overlay = _drops if weather.rain > 0 else null
	_sky.set_shader_parameter(&"sun", clock.sun)
	_sky.set_shader_parameter(&"daylight", clock.daylight)
	_sky.set_shader_parameter(&"cloud", weather.cloud)
	_sky.set_shader_parameter(&"flash", weather.flash)
	_room.camera_attributes.exposure_multiplier = _exposure * clock.exposure
	_room.environment.ambient_light_energy = 0.34 + 0.52 * clock.daylight
	_sun.look_at(clock.sun if clock.night else -clock.sun)
	_sun.light_color = Color("97b9ff") if clock.night else Color("ffab72").lerp(Color("fff5e5"), clock.daylight)
	var direct := 0.05 * smoothstep(0, 0.25, -clock.sun.y) if clock.night else 1.85 * smoothstep(0, 0.28, clock.sun.y)
	_sun.light_energy = direct * (1 - weather.cloud * 0.94)
	for light: Light3D in _lights:
		light.light_energy = _lights[light] * clock.house
	for lamp: StandardMaterial3D in _emitters:
		_emitters[lamp].emission_energy_multiplier = lamp.emission_energy_multiplier * clock.house
	_update_bounce()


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
	RenderingServer.lightmap_set_baked_exposure_normalization(bake.get_rid(), 1.0 / bounce)


func _blend_probes(active: bool) -> void:
	if active != _blending_probes:
		_blending_probes = active
		var speed: float = ProjectSettings.get_setting("rendering/lightmapping/probe_capture/update_speed")
		RenderingServer.lightmap_set_probe_capture_update_speed(1.0 if active else speed)


func _exit_tree() -> void:
	_blend_probes(false)
	for bake: LightmapGIData in [_night, DAY]:
		RenderingServer.lightmap_set_baked_exposure_normalization(bake.get_rid(), 1.0)
