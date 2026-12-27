extends Node3D

const Floor := preload("floor.gd")
const RiverDeck := preload("river_deck.gd")
const Neon := preload("res://worlds/shared/workspace_neon.gd")
const WorldProfile := preload("res://worlds/shared/world_profile.gd")
const Weather := preload("res://worlds/shared/weather.gd")
const TimeOfDay := preload("res://worlds/shared/time_of_day.gd")
const Binder := preload("res://core/presentation/desk_binder.gd")
const AudioDirector := preload("res://core/audio/audio_director.gd")
const Jungle := preload("res://decor/jungle/jungle.gd")
const SessionState := preload("res://core/session.gd")
const BOTANY_MATERIAL := preload("res://decor/botany/botany.tres")
const JUNGLE_KIT := preload("res://decor/jungle/jungle_kit.scn")

const LOW_NO_SHADOW_LIGHTS: Array[StringName] = [&"ArrivalEast", &"Board", &"Lounge", &"Rack", &"Salon"]
const FAR_FILL_LIGHTS: Array[StringName] = [&"ArrivalWest", &"Threshold", &"RiverHall", &"Veranda", &"SalonBooks", &"Library", &"StudyBooks"]
const DETAIL_PROBES: Array[StringName] = [&"RiverHallRefl", &"SalonRefl"]
const DECK_LAYER := 3
# South face of each room's central north teak column (COL_Z_N = -6.2, half-width 0.165),
# kept below the +Z knee brace (Y >= 3.21 at Z = -5.98) and clear of the central waterfall nave.
const NEON_POSITIONS: Array[Vector3] = [
	Vector3(7.5, 2.52, -5.98),
	Vector3(-7.5, 2.52, -5.98),
	Vector3(-23.6, 2.52, -5.98),
]

# Exact coordinates & scales of the 12 ribbed planter pots in Pavilion/PlanterPots (art/selva/build_pavilion.py).
const POT_PLANTINGS := [
	# [x, z, pot_scale, kit_mesh_name, foliage_scale, yaw_deg]
	[-2.48, -5.35, 1.00, "BananaPalm", 0.30, 28.0],
	[2.48, -5.35, 0.95, "BananaPalm", 0.28, -142.0],
	[2.55, 1.85, 1.00, "TreeFern", 0.28, 65.0],
	[-2.65, -1.55, 0.90, "TreeFern", 0.26, -34.0],
	[13.95, -5.55, 1.10, "BananaPalm", 0.33, 112.0],
	[15.95, 1.85, 0.95, "TreeFern", 0.28, -76.0],
	[-4.30, 4.75, 1.00, "TreeFern", 0.28, 15.0],
	[-11.45, 4.75, 0.95, "BananaPalm", 0.29, -52.0],
	[-13.25, -5.35, 1.12, "BananaPalm", 0.34, 44.0],
	[-18.10, -4.75, 0.95, "TreeFern", 0.29, 130.0],
	[-28.20, -5.45, 1.05, "BananaPalm", 0.31, -22.0],
	[-28.20, 5.25, 0.95, "TreeFern", 0.28, 88.0],
]

@onready var jungle := $Jungle as Jungle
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
		slot.set_meta(&"parquet_mask", 1 << (DECK_LAYER - 1))
		add_child(slot)
		_slots.append(slot)


func _ready() -> void:
	RenderingServer.instance_set_ignore_culling(($NightGI as LightmapGI).get_instance(), true)
	_bind_jungle_pbr()
	RiverDeck.new().build(self, ($outdoor_seat_cascade as Node3D).position)
	_populate_planter_pots()
	_build_rain_curtain()

	var key := $Lighting/Pendant as SpotLight3D
	for i in Floor.STATIONS.size():
		var station: Vector3 = Floor.STATIONS[i]
		var light := key
		if i > 0:
			light = key.duplicate() as SpotLight3D
			light.position = Vector3(station.x, key.position.y, station.z)
			light.shadow_enabled = false
			light.light_cull_mask = 3
			light.light_energy = 5.4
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


func _bind_jungle_pbr() -> void:
	jungle.bind_pbr_textures(
		"mossy_rock",
		load("res://decor/finishes/mossy_rock_color.res") as Texture2D,
		load("res://decor/finishes/mossy_rock_normal.res") as Texture2D,
		load("res://decor/finishes/mossy_rock_ao.res") as Texture2D,
		3.0,
	)
	jungle.bind_pbr_textures(
		"jungle_ground",
		load("res://decor/finishes/jungle_ground_color.res") as Texture2D,
		load("res://decor/finishes/jungle_ground_normal.res") as Texture2D,
		load("res://decor/finishes/jungle_ground_ao.res") as Texture2D,
		1.3,
	)
	jungle.bind_pbr_textures(
		"bark",
		load("res://decor/finishes/bark_color.res") as Texture2D,
		load("res://decor/finishes/bark_normal.res") as Texture2D,
		load("res://decor/finishes/bark_ao.res") as Texture2D,
		1.0,
	)


func _populate_planter_pots() -> void:
	# Root lush sculpted tropical ferns & dwarf banana palms cleanly inside each of
	# Pavilion/PlanterPots' 12 ribbed terracotta/basalt pots (no bare soil, no double-potting!).
	# Uses static (non-TIME) foliage materials so sheltered indoor planters never
	# invalidate cached interior shadow maps while keeping per-pot frustum culling.
	var holder := Node3D.new()
	holder.name = "PlanterFoliage"
	add_child(holder)

	var kit_root := JUNGLE_KIT.instantiate()
	var meshes: Dictionary[String, ArrayMesh] = {}
	for kind: String in ["TreeFern", "BananaPalm", "HangingVine"]:
		var src_node := kit_root.find_child(kind, true, false) as MeshInstance3D
		if src_node and src_node.mesh is ArrayMesh:
			var copy := (src_node.mesh as ArrayMesh).duplicate() as ArrayMesh
			for s in copy.get_surface_count():
				var orig := copy.surface_get_material(s)
				var mat_name := orig.resource_name if orig else "leaf_fern"
				copy.surface_set_material(s, jungle.static_material_for_key(mat_name))
			meshes[kind] = copy
	kit_root.free()
	RiverDeck.plant($RiverDeck, meshes)

	for idx in POT_PLANTINGS.size():
		var spec: Array = POT_PLANTINGS[idx]
		var kind: String = spec[3]
		if not meshes.has(kind):
			continue
		var mi := MeshInstance3D.new()
		mi.name = "PotPlant_%02d" % (idx + 1)
		mi.mesh = meshes[kind]
		var px: float = spec[0]
		var pz: float = spec[1]
		var pot_scale: float = spec[2]
		var f_scale: float = spec[4]
		var yaw: float = spec[5]
		mi.position = Vector3(px, 0.43 * pot_scale, pz)
		mi.rotation_degrees = Vector3(0.0, yaw, 0.0)
		mi.scale = Vector3.ONE * f_scale
		mi.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		holder.add_child(mi)


func _build_rain_curtain() -> void:
	var curtain := get_node_or_null("RainCurtain") as MeshInstance3D
	if not curtain:
		return
	# Follow the outside eaves, not the old lintel across the entrance.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top_y := 3.56
	var bot_y := -2.25
	var west := Vector3(-RiverDeck.EAVE, 0, -7.95)
	var east := Vector3(RiverDeck.EAVE, 0, -7.95)
	var nw := Vector3(west.x, 0, RiverDeck.NORTH)
	var ne := Vector3(east.x, 0, RiverDeck.NORTH)
	var runs := [
		[Vector3(-29.85, 0.0, -7.95), west],
		[west, nw], [nw, ne], [ne, east],
		[east, Vector3(17.75, 0.0, -7.95)],
		[Vector3(17.75, 0.0, 7.95), Vector3(-29.85, 0.0, 7.95)],
		[Vector3(-29.85, 0.0, 7.95), Vector3(-29.85, 0.0, -7.95)],
		[Vector3(17.75, 0.0, -7.95), Vector3(17.75, 0.0, 7.95)],
	]
	for run: Array in runs:
		var a: Vector3 = run[0]
		var b: Vector3 = run[1]
		var span := a.distance_to(b)
		var u_max := span * 0.12
		var height := 4.3 if minf(a.z, b.z) == RiverDeck.NORTH else top_y
		var p0 := Vector3(a.x, height, a.z)
		var p1 := Vector3(b.x, height, b.z)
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
	var deck := get_node_or_null("Pavilion/Deck") as MeshInstance3D
	if deck and deck.get_layer_mask_value(DECK_LAYER) != ultra:
		deck.set_layer_mask_value(DECK_LAYER, ultra)

	var overhead := $Lighting/Pendant as SpotLight3D
	overhead.light_size = 0.45 if ultra else 0.0
	overhead.light_specular = 0.02 if ultra else _pendant_specular
	($Lighting/Salon as SpotLight3D).light_size = 1.0 if ultra else 0.0
	($Lighting/Lounge as OmniLight3D).light_size = 0.14 if ultra else 0.0
	($Lighting/ArrivalEast as OmniLight3D).light_size = 0.18 if ultra else 0.0

	jungle.set_low_detail(low)
	jungle.set_reflections(_session.graphics.enabled("ssr"))
	BOTANY_MATERIAL.set_shader_parameter(&"low_detail", low)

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
	BOTANY_MATERIAL.set_shader_parameter(&"low_detail", false)


func set_time_weather(hour: float, weather: StringName) -> void:
	jungle.set_hour(hour)
	jungle.set_rain(1.0 if weather == &"rain" else 0.0)


func world_profile() -> WorldProfile:
	if _profile:
		return _profile
	_profile = WorldProfile.new()
	_profile.id = &"selva"
	_profile.display_name = "Selva"
	_profile.playable = true
	_profile.floor_plan = Floor.new()
	_profile.desk_scene = preload("res://worlds/meridian/desk/hero_desk.tscn")
	_profile.rack_position = Vector3(0.0, 0.0, 0.36)
	_profile.rack_scale = Vector3(0.89, 0.78, 1.0)
	_profile.board_position = Vector3(0.0, 1.49, 0.145)
	_profile.board_approach = Vector3(0.0, 0.0, -1.65)
	_profile.settings_sign_position = Vector3(-1.75, 1.46, 6.08)
	_profile.settings_sign_rotation_y = PI
	_profile.settings_approach = Vector3(-1.35, 0.0, 4.85)
	_profile.lift_chime_position = Vector3(2.35, 1.7, 5.1)
	_profile.room_names = PackedStringArray(Floor.ROOM_NAMES)
	_profile.sound_zones = [
		{"anchor": "sound_zone_lobby", "size": Vector3(6, 4, 6), "send": 0.16},
		{"anchor": "sound_zone_board", "size": Vector3(20, 4, 6), "send": 0.10},
		{"anchor": "sound_zone_reading", "size": Vector3(13, 4, 10), "send": 0.12},
		{"anchor": "sound_zone_veranda", "size": Vector3(10, 4, 10), "send": 0.14},
		{"anchor": "sound_zone_study", "size": Vector3(11, 4, 12), "send": 0.11},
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
