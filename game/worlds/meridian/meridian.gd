extends Node3D

const Floor := preload("floor.gd")
const Gallery := preload("gallery.gd")
const Neon := preload("res://worlds/shared/workspace_neon.gd")
const WorldProfile := preload("res://worlds/shared/world_profile.gd")
const Weather := preload("res://worlds/shared/weather.gd")
const TimeOfDay := preload("res://worlds/shared/time_of_day.gd")
const Binder := preload("res://core/presentation/desk_binder.gd")
const AudioDirector := preload("res://core/audio/audio_director.gd")
const District = preload("res://decor/district/district.gd")
const SessionState = preload("res://core/session.gd")
const BOTANY_MATERIAL := preload("res://decor/botany/botany.tres")
const LOW_NO_SHADOW_LIGHTS: Array[StringName] = [&"Lounge", &"Conversation", &"Bay", &"Rack"]
const FAR_FILL_LIGHTS: Array[StringName] = [&"North", &"Library", &"Threshold", &"Stacks", &"LibraryAisle", &"LibraryEntry", &"Gallery"]
const LOUNGE_PROBES: Array[StringName] = [&"EastBay", &"Salon"]
# Layer 1 remains lit by the room; layer 2 belongs to moving mascots.
const PARQUET_LAYER := 3

@onready var _west := $Studio/Balcony/West as StaticBody3D
@onready var _east := $Studio/Balcony/East as StaticBody3D
@onready var district := $District as District
@onready var _pendant_specular := ($Lighting/Pendant as SpotLight3D).light_specular
var _slots: Array[Marker3D] = []
var _secondary_pendants: Array[SpotLight3D] = []
var _neon_signs: Array[Neon] = []
var _profile: WorldProfile
var _session: SessionState
var _reflection: Node
var _warmup_probe: ReflectionProbe


# The loader validates and mounts before the world enters the tree.
func _init() -> void:
	for i in Floor.STATIONS.size():
		var address: Vector3 = Floor.STATIONS[i]
		var slot := Marker3D.new()
		slot.name = "desk_slot_reading_room" if i == 0 else "desk_slot_%02d" % (i + 1)
		slot.position = Vector3(address.x, 0, address.z)
		slot.rotation_degrees.y = address.y
		slot.set_meta(&"parquet_mask", 1 << (PARQUET_LAYER - 1))
		add_child(slot)
		_slots.append(slot)


func _ready() -> void:
	# The baked probe bounds only span the central studio (~[-12, 12] on X),
	# so looking outward from the east or west wings would frustum-cull NightGI
	# and drop the room lightmap to raw ambient light.
	RenderingServer.instance_set_ignore_culling(($NightGI as LightmapGI).get_instance(), true)
	var framing := $Studio/GalleryWalnut as MeshInstance3D
	framing.mesh = Gallery.veneer(framing.mesh)
	# The reading bay has the original key light. Other pendants use a short,
	# shadowless pool; the desk lamps supply contact shadows up close.
	var key := $Lighting/Pendant as SpotLight3D
	for i in Floor.STATIONS.size():
		var station: Vector3 = Floor.STATIONS[i]
		var light := key
		if i > 0:
			light = key.duplicate() as SpotLight3D
			light.position = Vector3(station.x, key.position.y, station.z)
			light.shadow_enabled = false
			light.light_cull_mask = 3
			light.light_energy = 5.0
			light.distance_fade_begin = 13.0
			$Lighting.add_child(light)
			_secondary_pendants.append(light)
		# Align the status halo with the bar fixture tiled at this station.
		light.rotation_degrees.y = station.y
		_slots[i].set_meta(&"pendant", light)
	_session = get_node_or_null("/root/Session") as SessionState
	if _session:
		_session.graphics.applied.connect(_apply_graphics)
		_apply_graphics(_session.graphics.preset, false)
	set_time_weather(23.0, &"clear")


# Drive both leaves and their collision with distance, not a timer. Even at
# sprint speed or on a slow frame they are fully pocketed before the crossing.
func _process(_delta: float) -> void:
	var eye := get_viewport().get_camera_3d()
	if not eye:
		return
	var p := eye.global_position
	var distance := maxf(absf(p.z + 7.12), absf(p.x - 3) - 1.25)
	var travel := 1.5 * (1.0 - smoothstep(0.62, 2.5, distance))
	if not is_equal_approx(travel, _east.position.x):
		_east.position.x = travel
		_west.position.x = -travel


func _apply_graphics(preset: String, live := true) -> void:
	var low := preset == "low"
	var ultra := preset == "ultra"
	var reflect_windows := ultra and _session.graphics.enabled("ssr")
	if reflect_windows and not _reflection:
		_reflection = preload("window_reflection.gd").new()
		$Studio/Panorama.add_child(_reflection)
	elif not reflect_windows and _reflection:
		_reflection.free()
		_reflection = null
	# Share Panorama's live mirror textures without adding another capture.
	for leaf: StaticBody3D in [_west, _east]:
		(leaf.get_node("Pane") as MeshInstance3D).material_override = ($Studio/Panorama as MeshInstance3D).get_active_material(0)
	var parquet := $Studio/Parquet as MeshInstance3D
	if parquet.get_layer_mask_value(PARQUET_LAYER) != ultra:
		parquet.set_layer_mask_value(PARQUET_LAYER, ultra)
	# The wide diffuser softens the tabletop shadow. Limit its broadened
	# highlight so the polished brass on the nameplate stays readable.
	var overhead := $Lighting/Pendant as SpotLight3D
	overhead.light_size = 0.55 if ultra else 0.0
	overhead.light_specular = 0.01 if ultra else _pendant_specular
	($Lighting/Lounge as OmniLight3D).light_size = 0.12 if ultra else 0.0
	($Lighting/Bay as OmniLight3D).light_size = 0.12 if ultra else 0.0
	district.set_low_detail(low)
	BOTANY_MATERIAL.set_shader_parameter(&"low_detail", low)
	for light_name: StringName in LOW_NO_SHADOW_LIGHTS:
		var light := $Lighting.get_node_or_null(NodePath(light_name)) as Light3D
		if light:
			light.shadow_enabled = not low
	for light_name: StringName in FAR_FILL_LIGHTS:
		var light := $Lighting.get_node_or_null(NodePath(light_name)) as Light3D
		if light:
			light.distance_fade_begin = 12.0 if low else 30.0 if ultra else 18.0
	for probe_name: StringName in LOUNGE_PROBES:
		var probe := $Lighting.get_node_or_null(NodePath(probe_name)) as ReflectionProbe
		if probe:
			probe.visible = not low
	for pendant: SpotLight3D in _secondary_pendants:
		pendant.distance_fade_begin = 9.0 if low else 26.0 if ultra else 13.0

	# Compile the desk reflection pipelines after a live change, before the walk to a desk.
	if live and not low and not _warmup_probe:
		_warmup_probe = ReflectionProbe.new()
		_warmup_probe.size = Vector3(60, 12, 30)
		_warmup_probe.position = Vector3(5.6, 1.15, 1.33)
		_warmup_probe.max_distance = 22
		_warmup_probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
		_warmup_probe.reflection_mask = 0
		add_child(_warmup_probe)
		for frame in 12:
			await RenderingServer.frame_post_draw
		_warmup_probe.free()
		_warmup_probe = null


func _exit_tree() -> void:
	if _session and _session.graphics.applied.is_connected(_apply_graphics):
		_session.graphics.applied.disconnect(_apply_graphics)
	BOTANY_MATERIAL.set_shader_parameter(&"low_detail", false)


func set_time_weather(hour: float, weather: StringName) -> void:
	district.set_hour(hour)
	district.set_rain(1.0 if weather == &"rain" else 0.0)


func world_profile() -> WorldProfile:
	if _profile:
		return _profile
	_profile = WorldProfile.new()
	_profile.id = &"meridian"
	_profile.display_name = "Meridian"
	_profile.playable = true
	_profile.floor_plan = Floor.new()
	_profile.desk_scene = preload("desk/hero_desk.tscn")
	_profile.rack_position = Vector3(0, 0, 0.33)
	_profile.rack_scale = Vector3.ONE
	_profile.board_position = Vector3(0, 1.325, 0.28)
	_profile.room_names = PackedStringArray(Floor.ROOM_NAMES)
	_profile.sound_zones = [
		{"anchor": "sound_zone_lobby", "size": Vector3(4, 4, 6), "send": 0.26},
		{"anchor": "sound_zone_board", "size": Vector3(22, 4, 6), "send": 0.12},
		{"anchor": "sound_zone_niche", "size": Vector3(4, 4, 6), "send": 0.19},
	]
	return _profile


func mount_default_desk() -> Node3D:
	return preload("desk/hero_desk.gd").mount(self)


func create_atmosphere() -> Node:
	return preload("atmosphere.gd").new()


func create_cutaway(binder: Binder) -> RefCounted:
	return preload("cutaway.gd").new(binder)


func mount_ambience(director: AudioDirector, weather: Weather, clock: TimeOfDay) -> Node:
	var ambience := preload("ambience.gd").new()
	ambience.mount(director, self, weather, clock)
	return ambience


func mount_room_decorations(binder: Binder) -> void:
	_neon_signs.clear()
	for i in Neon.BAYS.size():
		var neon := Neon.new(i)
		add_child(neon)
		_neon_signs.append(neon)
		binder.neon_signs.append(neon)


func paint_room_decorations(index: int, title: String) -> void:
	if index >= 0 and index < _neon_signs.size():
		_neon_signs[index].paint(title)
