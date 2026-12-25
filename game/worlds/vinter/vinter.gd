extends Node3D

const Floor := preload("floor.gd")
const Neon := preload("res://worlds/shared/workspace_neon.gd")
const WorldProfile := preload("res://worlds/shared/world_profile.gd")
const Weather := preload("res://worlds/shared/weather.gd")
const TimeOfDay := preload("res://worlds/shared/time_of_day.gd")
const Binder := preload("res://core/presentation/desk_binder.gd")
const AudioDirector := preload("res://core/audio/audio_director.gd")
const Alpine := preload("res://decor/alpine/alpine.gd")
const SessionState := preload("res://core/session.gd")
const ALPINE_KIT := preload("res://decor/alpine/alpine_kit.scn")
const HEARTH_FIRE_SHADER := preload("hearth_fire.gdshader")

const HEARTH_CENTER := Vector3(-15.50, 0.0, 5.95)
const HEARTH_FLAME_CENTER := Vector3(-15.50, 0.72, 5.72)
const WOOD_STOVE_CENTER := Vector3(16.05, 0.0, -4.15)
const WOOD_STOVE_FLAME_CENTER := Vector3(16.05, 0.56, -4.15)
const WOOD_STOVE_YAW := -0.72

const LOW_NO_SHADOW_LIGHTS: Array[StringName] = [&"ArrivalEast", &"Board", &"Lounge", &"Rack", &"Salon"]
const FAR_FILL_LIGHTS: Array[StringName] = [
	&"ArrivalWest", &"Threshold", &"GlacierHall", &"TimberLoft", &"DividerBooks", &"Library", &"StudyBooks",
]
const DETAIL_PROBES: Array[StringName] = [&"GlacierHallRefl", &"FiresideRefl"]
const FLOOR_LAYER := 3

# South face of each room's central north cedar column (COL_Z_N = -6.2, half-width 0.165),
# kept below the +Z knee brace and well clear of the central frozen lake & peak vista.
const NEON_POSITIONS: Array[Vector3] = [
	Vector3(7.5, 2.52, -5.98),
	Vector3(-7.5, 2.52, -5.98),
	Vector3(-23.6, 2.52, -5.98),
]

# Exact coordinates & scales of the 12 matte charcoal stoneware pots in Cabin/PlanterPots (art/vinter/build_cabin.py).
const POT_PLANTINGS := [
	# [x, z, pot_scale, foliage_scale, yaw_deg]
	[-2.45, -5.35, 1.00, 0.85, 24.0],
	[2.45, -5.35, 0.95, 0.80, -138.0],
	[2.45, 1.85, 0.95, 0.80, 62.0],
	[-2.55, -1.55, 0.90, 0.76, -34.0],
	[13.85, -5.45, 1.05, 0.88, 114.0],
	[15.95, 1.85, 0.95, 0.80, -76.0],
	[-4.35, 4.75, 1.00, 0.84, 18.0],
	[-11.45, 4.75, 0.95, 0.80, -54.0],
	[-13.25, -5.35, 1.10, 0.92, 42.0],
	[-18.05, -4.75, 0.95, 0.80, 128.0],
	[-28.15, -5.45, 1.05, 0.88, -22.0],
	[-28.15, 5.25, 0.95, 0.80, 86.0],
]

@onready var alpine := $Alpine as Alpine
@onready var _pendant_specular := ($Lighting/Pendant as SpotLight3D).light_specular
var _slots: Array[Marker3D] = []
var _secondary_pendants: Array[SpotLight3D] = []
var _neon_signs: Array[Neon] = []
var _profile: WorldProfile
var _session: SessionState
var _warmup_probe: ReflectionProbe


func _init() -> void:
	for i in Floor.STATIONS.size():
		var address: Vector3 = Floor.STATIONS[i]
		var slot := Marker3D.new()
		slot.name = "desk_slot_reading_room" if i == 0 else "desk_slot_%02d" % (i + 1)
		slot.position = Vector3(address.x, 0.0, address.z)
		slot.rotation_degrees.y = address.y
		slot.set_meta(&"parquet_mask", 1 << (FLOOR_LAYER - 1))
		add_child(slot)
		_slots.append(slot)


func _ready() -> void:
	RenderingServer.instance_set_ignore_culling(($NightGI as LightmapGI).get_instance(), true)
	_bind_alpine_pbr()
	_populate_planter_pots()
	_build_hearth_flames()
	_build_snow_curtain()

	var key := $Lighting/Pendant as SpotLight3D
	for i in Floor.STATIONS.size():
		var station: Vector3 = Floor.STATIONS[i]
		var light := key
		if i > 0:
			light = key.duplicate() as SpotLight3D
			light.position = Vector3(station.x, key.position.y, station.z)
			light.shadow_enabled = false
			light.light_cull_mask = 3
			light.light_energy = 5.6
			light.distance_fade_begin = 14.0
			$Lighting.add_child(light)
			_secondary_pendants.append(light)
		light.rotation_degrees.y = station.y
		_slots[i].set_meta(&"pendant", light)

	_session = get_node_or_null("/root/Session") as SessionState
	if _session:
		_session.graphics.applied.connect(_apply_graphics)
		_apply_graphics(_session.graphics.preset, false)
	set_time_weather(10.5, &"clear")


func _bind_alpine_pbr() -> void:
	alpine.bind_pbr_textures(
		"fresh_snow",
		load("res://decor/finishes/fresh_snow_color.res") as Texture2D,
		load("res://decor/finishes/fresh_snow_normal.res") as Texture2D,
		load("res://decor/finishes/fresh_snow_ao.res") as Texture2D,
		0.50,
	)
	alpine.bind_pbr_textures(
		"alpine_stone",
		load("res://decor/finishes/alpine_stone_color.res") as Texture2D,
		load("res://decor/finishes/alpine_stone_normal.res") as Texture2D,
		load("res://decor/finishes/alpine_stone_ao.res") as Texture2D,
		0.40,
	)
	alpine.bind_pbr_textures(
		"bark",
		load("res://decor/finishes/bark_color.res") as Texture2D,
		load("res://decor/finishes/bark_normal.res") as Texture2D,
		load("res://decor/finishes/bark_ao.res") as Texture2D,
		1.0,
	)


func _populate_planter_pots() -> void:
	# Root sculpted potted IndoorSpruce evergreens cleanly inside Cabin/PlanterPots'
	# 12 stoneware vessels using non-TIME static foliage materials so interior
	# Forward+ shadow-map caches stay 100% intact.
	var holder := Node3D.new()
	holder.name = "PlanterFoliage"
	add_child(holder)

	var kit_root := ALPINE_KIT.instantiate()
	var spruce_mesh: ArrayMesh = null
	var src_node := kit_root.find_child("IndoorSpruce", true, false) as MeshInstance3D
	if src_node and src_node.mesh is ArrayMesh:
		spruce_mesh = (src_node.mesh as ArrayMesh).duplicate() as ArrayMesh
		for s in spruce_mesh.get_surface_count():
			var orig := spruce_mesh.surface_get_material(s)
			var mat_name := orig.resource_name if orig else "indoor_needles"
			spruce_mesh.surface_set_material(s, alpine.static_material_for_key(mat_name))
	kit_root.free()

	if spruce_mesh == null:
		return
	for idx in POT_PLANTINGS.size():
		var spec: Array = POT_PLANTINGS[idx]
		var mi := MeshInstance3D.new()
		mi.name = "PotPlant_%02d" % (idx + 1)
		mi.mesh = spruce_mesh
		var px: float = spec[0]
		var pz: float = spec[1]
		var pot_scale: float = spec[2]
		var f_scale: float = spec[3]
		var yaw: float = spec[4]
		mi.position = Vector3(px, 0.45 * pot_scale, pz)
		mi.rotation_degrees = Vector3(0.0, yaw, 0.0)
		mi.scale = Vector3.ONE * f_scale
		mi.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		holder.add_child(mi)


func _build_hearth_flames() -> void:
	var holder := get_node_or_null("HearthFlames") as Node3D
	if holder == null:
		holder = Node3D.new()
		holder.name = "HearthFlames"
		add_child(holder)

	# 1) Volumetric crossed flame tongues dancing over the split birch logs in the stacked stone hearth.
	var hearth_specs: Array[Array] = [
		[Vector3(0.0, 0.06, -0.02), Vector2(0.86, 0.72), 0.0, 0.13],
		[Vector3(-0.20, 0.02, 0.02), Vector2(0.58, 0.58), 26.0, 0.47],
		[Vector3(0.20, 0.03, 0.01), Vector2(0.56, 0.60), -28.0, 0.81],
		[Vector3(0.0, 0.05, 0.04), Vector2(0.68, 0.64), 84.0, 1.29],
	]
	for idx in hearth_specs.size():
		var sp: Array = hearth_specs[idx]
		var offset: Vector3 = sp[0]
		var card_size: Vector2 = sp[1]
		var yaw_deg: float = sp[2]
		var seed_val: float = sp[3]
		var quad := QuadMesh.new()
		quad.size = card_size
		var mat := ShaderMaterial.new()
		mat.shader = HEARTH_FIRE_SHADER
		mat.set_shader_parameter(&"seed_offset", seed_val)
		mat.set_shader_parameter(&"intensity", 1.05)
		var mi := MeshInstance3D.new()
		mi.name = "HearthFlame_%d" % (idx + 1)
		mi.mesh = quad
		mi.material_override = mat
		mi.position = HEARTH_FLAME_CENTER + offset
		mi.rotation_degrees = Vector3(0.0, yaw_deg, 0.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		holder.add_child(mi)

	# 2) Compact glowing fire tongues visible through the cast-iron wood stove glass door.
	var stove_specs: Array[Array] = [
		[Vector3(0.0, 0.05, 0.0), Vector2(0.30, 0.34), rad_to_deg(WOOD_STOVE_YAW), 2.17],
		[Vector3(0.0, 0.04, 0.0), Vector2(0.28, 0.31), rad_to_deg(WOOD_STOVE_YAW) + 72.0, 2.83],
	]
	for idx in stove_specs.size():
		var sp: Array = stove_specs[idx]
		var offset: Vector3 = sp[0]
		var card_size: Vector2 = sp[1]
		var yaw_deg: float = sp[2]
		var seed_val: float = sp[3]
		var quad := QuadMesh.new()
		quad.size = card_size
		var mat := ShaderMaterial.new()
		mat.shader = HEARTH_FIRE_SHADER
		mat.set_shader_parameter(&"seed_offset", seed_val)
		mat.set_shader_parameter(&"intensity", 1.12)
		var mi := MeshInstance3D.new()
		mi.name = "StoveFlame_%d" % (idx + 1)
		mi.mesh = quad
		mi.material_override = mat
		mi.position = WOOD_STOVE_FLAME_CENTER + offset
		mi.rotation_degrees = Vector3(0.0, yaw_deg, 0.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		holder.add_child(mi)


func _build_snow_curtain() -> void:
	var curtain := get_node_or_null("SnowCurtain") as MeshInstance3D
	if not curtain:
		return
	# Four vertical snowfall curtain veils outside the panoramic windows beneath the snow eaves.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top_y := 3.60
	var bot_y := -2.25
	var runs := [
		[Vector3(-29.90, 0.0, -8.00), Vector3(17.80, 0.0, -8.00)],
		[Vector3(17.80, 0.0, 8.00), Vector3(-29.90, 0.0, 8.00)],
		[Vector3(-29.90, 0.0, 8.00), Vector3(-29.90, 0.0, -8.00)],
		[Vector3(17.80, 0.0, -8.00), Vector3(17.80, 0.0, 8.00)],
	]
	for run: Array in runs:
		var a: Vector3 = run[0]
		var b: Vector3 = run[1]
		var span := a.distance_to(b)
		var u_max := span * 0.12
		var p0 := Vector3(a.x, top_y, a.z)
		var p1 := Vector3(b.x, top_y, b.z)
		var p2 := Vector3(b.x, bot_y, b.z)
		var p3 := Vector3(a.x, bot_y, a.z)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(p0)
		st.set_uv(Vector2(u_max, 0.0))
		st.add_vertex(p1)
		st.set_uv(Vector2(u_max, 1.0))
		st.add_vertex(p2)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(p0)
		st.set_uv(Vector2(u_max, 1.0))
		st.add_vertex(p2)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(p3)
	st.generate_normals()
	curtain.mesh = st.commit()
	curtain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	curtain.gi_mode = GeometryInstance3D.GI_MODE_DISABLED


func _apply_graphics(preset: String, live := true) -> void:
	var low := preset == "low"
	var ultra := preset == "ultra"
	var floor_mesh := get_node_or_null("Cabin/Floor") as MeshInstance3D
	if floor_mesh and floor_mesh.get_layer_mask_value(FLOOR_LAYER) != ultra:
		floor_mesh.set_layer_mask_value(FLOOR_LAYER, ultra)

	var overhead := $Lighting/Pendant as SpotLight3D
	overhead.light_size = 0.45 if ultra else 0.0
	overhead.light_specular = 0.02 if ultra else _pendant_specular
	($Lighting/Lounge as OmniLight3D).light_size = 0.0
	($Lighting/ArrivalEast as OmniLight3D).light_size = 0.0
	($Lighting/HearthFire as OmniLight3D).light_size = 0.22 if ultra else 0.0

	alpine.set_low_detail(low)
	alpine.set_reflections(_session.graphics.enabled("ssr"))

	for light_name: StringName in LOW_NO_SHADOW_LIGHTS:
		var light := $Lighting.get_node_or_null(NodePath(light_name)) as Light3D
		if light:
			light.shadow_enabled = not low
	for light_name: StringName in FAR_FILL_LIGHTS:
		var light := $Lighting.get_node_or_null(NodePath(light_name)) as Light3D
		if light:
			light.distance_fade_begin = 12.0 if low else 30.0 if ultra else 18.0
	for probe_name: StringName in DETAIL_PROBES:
		var probe := $Lighting.get_node_or_null(NodePath(probe_name)) as ReflectionProbe
		if probe:
			probe.visible = not low
	for pendant: SpotLight3D in _secondary_pendants:
		pendant.distance_fade_begin = 10.0 if low else 26.0 if ultra else 14.0

	if live and not low and not _warmup_probe:
		_warmup_probe = ReflectionProbe.new()
		_warmup_probe.size = Vector3(56, 12, 24)
		_warmup_probe.position = Vector3(-6.0, 1.5, 0.0)
		_warmup_probe.max_distance = 22
		_warmup_probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
		_warmup_probe.reflection_mask = 0
		add_child(_warmup_probe)
		for _frame in 12:
			await RenderingServer.frame_post_draw
		if is_instance_valid(_warmup_probe):
			_warmup_probe.free()
		_warmup_probe = null


func _exit_tree() -> void:
	if _session and _session.graphics.applied.is_connected(_apply_graphics):
		_session.graphics.applied.disconnect(_apply_graphics)


func set_time_weather(hour: float, weather: StringName) -> void:
	alpine.set_hour(hour)
	alpine.set_snow(1.0 if weather == &"rain" else (0.35 if weather == &"drizzle" else 0.0))


func world_profile() -> WorldProfile:
	if _profile:
		return _profile
	_profile = WorldProfile.new()
	_profile.id = &"vinter"
	_profile.display_name = "Vinter"
	_profile.playable = true
	_profile.floor_plan = Floor.new()
	_profile.desk_scene = preload("res://worlds/meridian/desk/hero_desk.tscn")
	_profile.rack_position = Vector3(0.0, 0.0, 0.36)
	_profile.rack_scale = Vector3(0.89, 0.78, 1.0)
	_profile.board_position = Vector3(0.0, 1.44, 0.145)
	_profile.board_approach = Vector3(-1.70, 0.0, -1.65)
	_profile.settings_sign_position = Vector3(-1.75, 1.38, 6.075)
	_profile.settings_sign_rotation_y = PI
	_profile.settings_approach = Vector3(-1.35, 0.0, 4.85)
	_profile.lift_chime_position = Vector3(2.35, 1.7, 5.1)
	_profile.room_names = PackedStringArray(Floor.ROOM_NAMES)
	_profile.sound_zones = [
		{"anchor": "sound_zone_lobby", "size": Vector3(6, 4, 6), "send": 0.16},
		{"anchor": "sound_zone_board", "size": Vector3(20, 4, 6), "send": 0.10},
		{"anchor": "sound_zone_glacier", "size": Vector3(13, 4, 10), "send": 0.12},
		{"anchor": "sound_zone_loft", "size": Vector3(10, 4, 10), "send": 0.13},
		{"anchor": "sound_zone_study", "size": Vector3(11, 4, 12), "send": 0.10},
	]
	return _profile


func mount_default_desk() -> Node3D:
	return preload("res://worlds/meridian/desk/hero_desk.gd").mount(self)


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
	for i in NEON_POSITIONS.size():
		var neon := Neon.new(i, NEON_POSITIONS[i])
		add_child(neon)
		_neon_signs.append(neon)
		binder.neon_signs.append(neon)


func paint_room_decorations(index: int, title: String) -> void:
	if index >= 0 and index < _neon_signs.size():
		_neon_signs[index].paint(title)
