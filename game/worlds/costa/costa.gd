extends Node3D

const Floor := preload("floor.gd")
const WorldLoader := preload("res://core/world_loader.gd")
const Neon := preload("res://worlds/shared/workspace_neon.gd")
const WorldProfile := preload("res://worlds/shared/world_profile.gd")
const Weather := preload("res://worlds/shared/weather.gd")
const TimeOfDay := preload("res://worlds/shared/time_of_day.gd")
const Binder := preload("res://core/presentation/desk_binder.gd")
const AudioDirector := preload("res://core/audio/audio_director.gd")
const Coastal := preload("res://decor/coastal/coastal.gd")
const SessionState := preload("res://core/session.gd")
const OLIVE_SCENE := preload("res://decor/botany/olive.tscn")
const HEARTH_FIRE_SHADER := preload("hearth_fire.gdshader")
const INFINITY_POOL_SHADER := preload("infinity_pool.gdshader")

const HEARTH_CENTER := Vector3(-15.50, 0.0, 5.95)
const HEARTH_FLAME_CENTER := Vector3(-15.50, 0.78, 5.74)
const HEARTH_FIREBACK_POS := Vector3(-15.50, 0.86, 6.035)

const LOW_NO_SHADOW_LIGHTS: Array[StringName] = [&"ArrivalEast", &"Board", &"Lounge", &"Rack", &"Salon"]
const FAR_FILL_LIGHTS: Array[StringName] = [
	&"ArrivalWest", &"Threshold", &"SeaTerrace", &"ArchGallery", &"DividerBooks",
	&"Library", &"StudyBooks", &"TerraceLanternWest", &"TerraceLanternEast",
	&"TerraceLanternFarWest", &"TerraceLanternFarEast",
	&"ResortLanternEastA", &"ResortLanternEastB",
	&"ResortLanternWestA", &"ResortLanternWestB", &"ResortLanternWestC",
	&"SconceNaveNW", &"SconceNaveNE", &"SconceNaveMidW", &"SconceNaveMidE",
	&"SconceNaveSW", &"SconceNaveSE", &"SconceNorthFireside", &"SconceNorthEast",
	&"SconceSouthStudy", &"SconceSouthDivider", &"SconceSouthGallery",
	&"SconceSouthTerraceW", &"SconceSouthTerraceE", &"SconceStudyWest", &"SconceLoungeEast",
	&"ArchUplightNaveNW", &"ArchUplightNaveNE", &"ArchUplightNaveSW", &"ArchUplightNaveSE",
	&"ArchUplightStudyN", &"ArchUplightStudyS",
]
const DETAIL_PROBES: Array[StringName] = [&"SeaTerraceRefl", &"FiresideRefl"]
const FLOOR_LAYER := 3

# South face of each room's central north pier (COL_Z_N = -6.20),
# kept well clear of the central Mediterranean cove & luxury yacht vista (X in [-2.85, 2.85]).
const NEON_POSITIONS: Array[Vector3] = [
	Vector3(7.50, 2.52, -5.97),   # Sea Terrace (East)
	Vector3(-7.50, 2.52, -5.97),  # Arch Gallery (Center-West)
	Vector3(-23.60, 2.52, -5.97), # Cliff Study (Far West)
]

# Exact coordinates & scales of the 12 terracotta & charcoal stoneware vessels in Villa/PlanterPots.
const POT_PLANTINGS := [
	# [x, z, pot_scale, olive_scale, yaw_deg] — mount olive.tscn at y = 0.06 * pot_scale
	[-2.45, -5.35, 1.02, 0.86, 34.0],
	[2.45, -5.35, 1.00, 0.84, -142.0],
	[2.45, 1.85, 0.95, 0.80, -110.0],
	[-2.45, 1.85, 0.95, 0.80, 52.0],
	[13.85, -5.45, 1.05, 0.88, 114.0],
	[15.95, 1.85, 0.95, 0.80, -76.0],
	[-4.35, 4.75, 1.00, 0.84, 18.0],
	[-11.45, 4.75, 0.95, 0.80, -54.0],
	[-13.25, -5.35, 1.10, 0.92, 42.0],
	[-18.05, -4.75, 0.95, 0.80, 128.0],
	[-28.15, -5.45, 1.05, 0.88, -22.0],
	[-28.15, 5.25, 0.95, 0.80, 86.0],
]

@onready var _loader := get_parent() as WorldLoader
@onready var _west_leaf := $Villa/SliderWest as MeshInstance3D
@onready var _east_leaf := $Villa/SliderEast as MeshInstance3D
@onready var coastal := $Coastal as Coastal
@onready var _pendant_specular := ($Lighting/Pendant as SpotLight3D).light_specular
var _slots: Array[Marker3D] = []
var _secondary_pendants: Array[SpotLight3D] = []
var _neon_signs: Array[Neon] = []
var _profile: WorldProfile
var _session: SessionState
var _warmup_probe: ReflectionProbe
var _pool_mat: ShaderMaterial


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
	_bind_coastal_pbr()
	_bind_infinity_pool()
	_populate_planter_pots()
	_build_hearth_flames()
	_build_rain_curtain()
	# SM_Salon, in the same order and yaw as build_salon in build_villa.py.
	_mount_lounger(7.35, -10.0, 8.25)
	_mount_lounger(9.75, -14.0, 8.75)
	_mount_lounger(-7.25, 12.0, -8.25)
	_mount_lounger(-9.65, 8.0, -8.75)

	var key := $Lighting/Pendant as SpotLight3D
	for i in Floor.STATIONS.size():
		var station: Vector3 = Floor.STATIONS[i]
		var light := key
		if i > 0:
			light = key.duplicate() as SpotLight3D
			light.position = Vector3(station.x, key.position.y, station.z)
			light.shadow_enabled = false
			light.light_cull_mask = 3
			light.light_energy = 3.8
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


func _mount_lounger(x: float, yaw: float, aisle: float) -> void:
	var seat := Node3D.new()
	seat.name = "outdoor_seat_%s" % roundi(x * 100)
	var frame := Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)), Vector3(x, -0.024, -7.62))
	seat.transform = frame.translated_local(Vector3(0, 0.371, -0.32))
	add_child(seat)
	var approach := Marker3D.new()
	approach.name = "Approach"
	approach.position = seat.transform.affine_inverse() * Vector3(aisle, 0, -8.15)
	seat.add_child(approach)
	var eye := Marker3D.new()
	eye.name = "View"
	# Sit forward of the raised backrest, high enough for the yacht to
	# clear the bronze cap rail, with the water and footrest in view.
	eye.position = Vector3(0, 0.98, 0.53)
	eye.rotation_degrees.x = -5.5
	seat.add_child(eye)


func _process(_delta: float) -> void:
	# Track the walker even when the overview takes over the camera.
	var visitor := _loader.user if _loader else get_viewport().get_camera_3d()
	if not visitor:
		return
	# A spatial ease rather than a timed tween: reverse without a jump and
	# guarantee full shoulder clearance even when sprinting in either direction.
	var point := visitor.global_position
	var distance := Vector2(point.x, point.z + 6.2).length()
	var slide := 0.92 * (1.0 - smoothstep(1.2, 2.6, distance))
	if not is_equal_approx(_east_leaf.position.x, slide):
		_east_leaf.position.x = slide
		_west_leaf.position.x = -slide


func _bind_coastal_pbr() -> void:
	coastal.bind_pbr_textures(
		"cliff_limestone",
		load("res://decor/finishes/cliff_limestone_color.res") as Texture2D,
		load("res://decor/finishes/cliff_limestone_normal.res") as Texture2D,
		load("res://decor/finishes/cliff_limestone_ao.res") as Texture2D,
		0.18,
	)
	var bark_color := load("res://decor/finishes/bark_color.res") as Texture2D
	var bark_normal := load("res://decor/finishes/bark_normal.res") as Texture2D
	var bark_ao := load("res://decor/finishes/bark_ao.res") as Texture2D
	coastal.bind_pbr_textures("bark", bark_color, bark_normal, bark_ao, 1.0)
	coastal.bind_pbr_textures("pine_bark", bark_color, bark_normal, bark_ao, 1.0)


func _bind_infinity_pool() -> void:
	var pool := get_node_or_null("Villa/InfinityWater") as MeshInstance3D
	if pool == null:
		return
	_pool_mat = ShaderMaterial.new()
	_pool_mat.shader = INFINITY_POOL_SHADER
	pool.material_override = _pool_mat
	pool.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pool.gi_mode = GeometryInstance3D.GI_MODE_DISABLED


func infinity_pool_material() -> ShaderMaterial:
	return _pool_mat


func _populate_planter_pots() -> void:
	# Mount sculpted shared olive.tscn trees rooted cleanly inside Villa/PlanterPots'
	# 12 hand-thrown terracotta & charcoal stoneware vessels using the non-TIME static
	# botany shader so Forward+ shadow-map caches stay intact.
	var holder := Node3D.new()
	holder.name = "PlanterFoliage"
	add_child(holder)

	for idx in POT_PLANTINGS.size():
		var spec: Array = POT_PLANTINGS[idx]
		var olive := OLIVE_SCENE.instantiate() as MeshInstance3D
		if olive == null:
			continue
		olive.name = "PotPlant_%02d" % (idx + 1)
		var px: float = spec[0]
		var pz: float = spec[1]
		var pot_scale: float = spec[2]
		var o_scale: float = spec[3]
		var yaw: float = spec[4]
		olive.position = Vector3(px, 0.06 * pot_scale, pz)
		olive.rotation_degrees = Vector3(0.0, yaw, 0.0)
		olive.scale = Vector3.ONE * o_scale
		olive.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		olive.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
		holder.add_child(olive)


func _build_hearth_flames() -> void:
	# Mount a soot-dark matte refractory fireback inside the Cycladic arched firebox (Z=6.035),
	# cleanly in front of the arched hearth_ash back liner (Z=6.05) with zero z-fighting.
	if get_node_or_null("HearthFireback") == null:
		var back_mesh := BoxMesh.new()
		back_mesh.size = Vector3(1.26, 0.90, 0.02)
		var back_mat := StandardMaterial3D.new()
		back_mat.resource_name = "soot_fireback"
		back_mat.albedo_color = Color(0.024, 0.022, 0.021, 1.0)
		back_mat.roughness = 0.98
		back_mat.metallic = 0.0
		back_mat.metallic_specular = 0.10
		var fireback := MeshInstance3D.new()
		fireback.name = "HearthFireback"
		fireback.mesh = back_mesh
		fireback.material_override = back_mat
		fireback.position = HEARTH_FIREBACK_POS
		fireback.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		fireback.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		add_child(fireback)

	var holder := get_node_or_null("HearthFlames") as Node3D
	if holder == null:
		holder = Node3D.new()
		holder.name = "HearthFlames"
		add_child(holder)

	# Compact crossed olive-wood flame tongues nestled neatly inside the Cycladic hearth grate.
	var hearth_specs: Array[Array] = [
		[Vector3(-0.02, 0.05, 0.00), Vector2(0.62, 0.62), 0.0, 0.19],
		[Vector3(-0.18, -0.01, 0.02), Vector2(0.38, 0.46), 24.0, 0.53],
		[Vector3(0.17, 0.00, 0.01), Vector2(0.36, 0.44), -26.0, 0.87],
		[Vector3(0.01, 0.02, 0.02), Vector2(0.44, 0.50), 82.0, 1.37],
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
		mat.set_shader_parameter(&"intensity", 0.86)
		var mi := MeshInstance3D.new()
		mi.name = "HearthFlame_%d" % (idx + 1)
		mi.mesh = quad
		mi.material_override = mat
		mi.position = HEARTH_FLAME_CENTER + offset
		mi.rotation_degrees = Vector3(0.0, yaw_deg, 0.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		holder.add_child(mi)


func _build_rain_curtain() -> void:
	var curtain := get_node_or_null("RainCurtain") as MeshInstance3D
	if not curtain:
		return
	# Four delicate coastal squall curtains outside the panoramic glazing & cantilevered pergola eaves.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top_y := 4.35
	var bot_y := -2.25
	var seaward := -11.5 # Beyond both the pergola and the glass pool rail.
	var runs := [
		[Vector3(-30.10, 0.0, seaward), Vector3(18.00, 0.0, seaward)],
		[Vector3(18.00, 0.0, 7.80), Vector3(-30.10, 0.0, 7.80)],
		[Vector3(-30.10, 0.0, 7.80), Vector3(-30.10, 0.0, seaward)],
		[Vector3(18.00, 0.0, seaward), Vector3(18.00, 0.0, 7.80)],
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
	var floor_mesh := get_node_or_null("Villa/Floor") as MeshInstance3D
	if floor_mesh and floor_mesh.get_layer_mask_value(FLOOR_LAYER) != ultra:
		floor_mesh.set_layer_mask_value(FLOOR_LAYER, ultra)

	var overhead := $Lighting/Pendant as SpotLight3D
	overhead.light_size = 0.45 if ultra else 0.0
	overhead.light_specular = 0.02 if ultra else _pendant_specular
	($Lighting/Lounge as OmniLight3D).light_size = 0.0
	($Lighting/ArrivalEast as OmniLight3D).light_size = 0.0
	($Lighting/HearthFire as OmniLight3D).light_size = 0.22 if ultra else 0.0

	coastal.set_low_detail(low)
	coastal.set_reflections(_session.graphics.enabled("ssr"))
	if _pool_mat:
		_pool_mat.set_shader_parameter(&"low_detail", low)
		_pool_mat.set_shader_parameter(&"reflections", _session.graphics.enabled("ssr"))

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
	coastal.set_hour(hour)
	coastal.set_rain(1.0 if weather == &"rain" else (0.35 if weather == &"drizzle" else 0.0))


func world_profile() -> WorldProfile:
	if _profile:
		return _profile
	_profile = WorldProfile.new()
	_profile.id = &"costa"
	_profile.display_name = "Costa"
	_profile.playable = true
	_profile.floor_plan = Floor.new()
	_profile.desk_scene = preload("res://worlds/meridian/desk/hero_desk.tscn")
	_profile.rack_position = Vector3(0.0, 0.0, 0.36)
	_profile.rack_scale = Vector3(0.89, 0.78, 1.0)
	_profile.board_position = Vector3(0.0, 1.49, 0.145)
	_profile.board_approach = Vector3(0.0, 0.0, -1.65)
	_profile.settings_sign_position = Vector3(-1.75, 1.38, 6.075)
	_profile.settings_sign_rotation_y = PI
	_profile.settings_approach = Vector3(-1.35, 0.0, 4.85)
	_profile.lift_chime_position = Vector3(2.35, 1.7, 5.1)
	_profile.room_names = PackedStringArray(Floor.ROOM_NAMES)
	_profile.sound_zones = [
		{"anchor": "sound_zone_lobby", "size": Vector3(6, 4, 6), "send": 0.18},
		{"anchor": "sound_zone_board", "size": Vector3(20, 4, 6), "send": 0.12},
		{"anchor": "sound_zone_terrace", "size": Vector3(13, 4, 10), "send": 0.14},
		{"anchor": "sound_zone_gallery", "size": Vector3(10, 4, 10), "send": 0.15},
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
