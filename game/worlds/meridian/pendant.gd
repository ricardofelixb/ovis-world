extends SpotLight3D

## Overhead desk pendant. Atmosphere sets the house level; DeskCues may claim
## it with a status tone that stays lit in daylight.

# Encloses the studio's emissive diffuser strip (2.656 × 0.089 m, 9 cm above
# the light) and tucks its top into the brass housing.
const HALO := Vector3(2.664, 0.093, 0.02)
const LIFT := 0.09
const GLOW := 2.6
# A tinted pool competes with the sun by day; the night bake needs less.
const DAY := 1.6

var house := 1.0:
	set(value):
		house = value
		_update_energy()
var level := 1.0:
	set(value):
		level = value
		_update_energy()
		_glow.emission_energy_multiplier = GLOW * level
var tone := Color.TRANSPARENT
var _base: float
var _color: Color
var _bake: BakeMode
var _halo: MeshInstance3D
var _mascot_fill: SpotLight3D
var _glow := StandardMaterial3D.new()


func _ready() -> void:
	_base = light_energy
	_color = light_color
	_bake = light_bake_mode
	_glow.albedo_color = Color.BLACK
	_glow.emission_enabled = true
	var box := BoxMesh.new()
	box.size = HALO
	box.material = _glow
	_halo = MeshInstance3D.new()
	_halo.mesh = box
	_halo.position.z = LIFT
	_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_halo.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	# Internal, so pendant copies build their own halo (kept at child index 0).
	add_child(_halo, false, INTERNAL_MODE_BACK)
	# Keep shadow-casting pendants cached on layer 1; light animated layer-2 mascots
	# with a shadowless twin so mascot motion never invalidates the room shadow map.
	if shadow_enabled and light_cull_mask == 1:
		_mascot_fill = SpotLight3D.new()
		_mascot_fill.light_color = light_color
		_mascot_fill.light_energy = light_energy
		_mascot_fill.light_bake_mode = Light3D.BAKE_DYNAMIC
		_mascot_fill.light_cull_mask = 2
		_mascot_fill.spot_range = spot_range
		_mascot_fill.spot_angle = spot_angle
		_mascot_fill.spot_attenuation = spot_attenuation
		_mascot_fill.shadow_enabled = false
		_mascot_fill.distance_fade_enabled = distance_fade_enabled
		_mascot_fill.distance_fade_begin = distance_fade_begin
		_mascot_fill.distance_fade_length = distance_fade_length
		add_child(_mascot_fill, false, INTERNAL_MODE_BACK)
	show_status(tone, level)


func show_status(color: Color, strength: float) -> void:
	tone = color
	level = strength
	if not _halo:
		return
	var claimed := tone.a > 0.0
	light_color = tone if claimed else _color
	# Lightmapped floors skip static lights; a claimed pool must draw in real time.
	light_bake_mode = BAKE_DYNAMIC if claimed else _bake
	_halo.visible = claimed
	_glow.emission = tone
	if _mascot_fill:
		_mascot_fill.light_color = light_color


func release() -> void:
	show_status(Color.TRANSPARENT, 1.0)


func _update_energy() -> void:
	if not _halo:
		return
	var claimed := tone.a > 0.0
	light_energy = _base * (level * lerpf(DAY, 1.0, house) if claimed else house)
	visible = claimed or house > 0.001
	if _mascot_fill:
		_mascot_fill.light_energy = light_energy
		_mascot_fill.visible = visible
