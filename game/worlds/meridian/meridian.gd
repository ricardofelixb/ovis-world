extends Node3D

const Floor := preload("floor.gd")
const District = preload("res://decor/district/district.gd")
const SessionState = preload("res://core/session.gd")
const BOTANY_MATERIAL := preload("res://decor/botany/botany.tres")
const LOW_NO_SHADOW_LIGHTS: Array[StringName] = [&"Lounge", &"Conversation", &"Bay", &"Rack"]
const FAR_FILL_LIGHTS: Array[StringName] = [&"North", &"Library", &"Threshold", &"Stacks", &"LibraryAisle", &"LibraryEntry", &"Gallery"]
const LOUNGE_PROBES: Array[StringName] = [&"EastBay", &"Salon"]
const ULTRA_LIGHT_SIZES: Dictionary[StringName, float] = {
	&"Moon": 0.28, &"Meridian": 0.16, &"Wash": 0.18, &"Pendant": 0.14,
	&"Lounge": 0.14, &"Conversation": 0.14, &"Bay": 0.14, &"Rack": 0.14,
}

@onready var district := $District as District
var _slots: Array[Marker3D] = []
var _secondary_pendants: Array[SpotLight3D] = []
var _session: SessionState


# The loader validates and mounts before the world enters the tree.
func _init() -> void:
	for i in Floor.STATIONS.size():
		var address: Vector3 = Floor.STATIONS[i]
		var slot := Marker3D.new()
		slot.name = "desk_slot_reading_room" if i == 0 else "desk_slot_%02d" % (i + 1)
		slot.position = Vector3(address.x, 0, address.z)
		slot.rotation_degrees.y = address.y
		add_child(slot)
		_slots.append(slot)


func _ready() -> void:
	# The baked probe bounds only span the central studio (~[-12, 12] on X),
	# so looking outward from the east or west wings would frustum-cull NightGI
	# and drop the room lightmap to raw ambient light.
	RenderingServer.instance_set_ignore_culling(($NightGI as LightmapGI).get_instance(), true)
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
		_apply_graphics(_session.graphics.preset)
	set_time_weather(23.0, &"clear")


func _apply_graphics(preset: String) -> void:
	var low := preset == "low"
	var ultra := preset == "ultra"
	district.set_low_detail(low)
	BOTANY_MATERIAL.set_shader_parameter(&"low_detail", low)
	for light_name: StringName in LOW_NO_SHADOW_LIGHTS:
		var light := $Lighting.get_node_or_null(NodePath(light_name)) as Light3D
		if light:
			light.shadow_enabled = not low
	for light_name: StringName in ULTRA_LIGHT_SIZES:
		var light := $Lighting.get_node_or_null(NodePath(light_name))
		var size := ULTRA_LIGHT_SIZES[light_name] if ultra else 0.0
		if light is SpotLight3D:
			(light as SpotLight3D).light_size = size
		elif light is OmniLight3D:
			(light as OmniLight3D).light_size = size
	for light_name: StringName in FAR_FILL_LIGHTS:
		var light := $Lighting.get_node_or_null(NodePath(light_name)) as Light3D
		if light:
			light.distance_fade_begin = 12.0 if low else 18.0
	for probe_name: StringName in LOUNGE_PROBES:
		var probe := $Lighting.get_node_or_null(NodePath(probe_name)) as ReflectionProbe
		if probe:
			probe.visible = not low
	for pendant: SpotLight3D in _secondary_pendants:
		pendant.distance_fade_begin = 9.0 if low else 13.0


func _exit_tree() -> void:
	if _session and _session.graphics.applied.is_connected(_apply_graphics):
		_session.graphics.applied.disconnect(_apply_graphics)
	BOTANY_MATERIAL.set_shader_parameter(&"low_detail", false)


func set_time_weather(hour: float, weather: StringName) -> void:
	district.set_hour(hour)
	district.set_rain(1.0 if weather == &"rain" else 0.0)
