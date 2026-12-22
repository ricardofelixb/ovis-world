class_name HeroDesk
extends Node3D

## Parent at a desk_slot_* marker. The guest looks down local -Z.
## The mascot faces +Z, home row 30 cm ahead.
const SessionState = preload("res://core/session.gd")
const District = preload("res://decor/district/district.gd")
const MONITOR_SURFACE := ^"monitor_surface"
const LAMP := ^"lamp"
const FLAG := ^"flag"
const NAMEPLATE := ^"nameplate"
const KEYBOARD := ^"keyboard"
const MUG := ^"mug"
const SEAT_MASCOT := ^"seat_mascot"
const SEAT_GUEST := ^"seat_guest"
const FOCUS_CAMERA := ^"focus_camera"
## Ultra draws each Folio LOD this much farther; 0.0 (unbounded) stays 0.0.
const ULTRA_LOD_SCALE := 2.5
const NAMEPLATE_SCALE := 1.30
const FIXED_PIECES := ["SM_Display", "SM_Guest", "SM_Joinery", "SM_Keys", "SM_Mascot", "SM_Pivot", "SM_Stationery", "SM_Stem"]
static var _joinery: Dictionary[String, ArrayMesh] = {}

@onready var monitor_surface := get_node(MONITOR_SURFACE) as MeshInstance3D
@onready var _card := $Terminal as SubViewport
@onready var _bulb := $lamp/Bulb as SpotLight3D
@onready var _probe := $GlassProbe as ReflectionProbe
var _session: SessionState
var _low := false
var _ultra := false
var _reduced := false
var _close := false
var _floor_shadow: Decal
var _lod_ranges: Dictionary[MeshInstance3D, Vector2] = {}


static func mount(room: Node3D) -> Node3D:
	var slot := room.get_node("desk_slot_reading_room")
	var desk := (load("res://worlds/meridian/desk/hero_desk.tscn") as PackedScene).instantiate() as Node3D
	slot.add_child(desk)
	return desk


func _room_has_lightmap() -> bool:
	var ancestor := get_parent()
	while ancestor:
		for child in ancestor.get_children():
			if child is LightmapGI:
				return true
		ancestor = ancestor.get_parent()
	return false


# The studio bake addresses individual pieces. Only the dynamically lit room
# can share one surface per finish, leaving sockets and emissive plates local.
func _batch_joinery(suffix: String) -> void:
	var target := $Folio.get_node("SM_Joinery" + suffix) as MeshInstance3D
	var build := not _joinery.has(suffix)
	var surfaces: Dictionary[Material, SurfaceTool] = {}
	for piece: String in FIXED_PIECES:
		var part := $Folio.get_node(piece + suffix) as MeshInstance3D
		if build:
			for i in part.mesh.get_surface_count():
				var finish := part.get_active_material(i)
				if not surfaces.has(finish):
					surfaces[finish] = SurfaceTool.new()
				surfaces[finish].append_from(part.mesh, i, part.transform)
		if part != target:
			$Folio.remove_child(part)
			part.queue_free()
	if build:
		var merged := ArrayMesh.new()
		for finish in surfaces:
			surfaces[finish].set_material(finish)
			surfaces[finish].commit(merged)
		_joinery[suffix] = merged
	# The walnut override belongs to the old surface order. The merged mesh
	# already includes each active finish, including that override.
	for i in target.get_surface_override_material_count():
		target.set_surface_override_material(i, null)
	# Expand symmetrically so the display and stools don't shift the point
	# used for LOD distances and dynamic lightmap sampling.
	var center := target.transform * target.get_aabb().get_center()
	target.transform = Transform3D.IDENTITY
	target.mesh = _joinery[suffix]
	var bounds := target.get_aabb().grow(0.00001) # Allow for rounding at the mirrored edge.
	target.custom_aabb = bounds.merge(AABB(2 * center - bounds.end, bounds.size))


func _ready() -> void:
	var room_gi := _room_has_lightmap()
	if room_gi:
		# A room with its own LightmapGI lights all desk LODs dynamically so
		# BAKE_STATIC station pendants never pop off at the 3.5 m LOD0 boundary.
		var joinery_gi := get_node_or_null("JoineryGI") as LightmapGI
		if joinery_gi:
			joinery_gi.light_data = null
			remove_child(joinery_gi)
			joinery_gi.queue_free()
		for suffix: String in ["", "_LOD1", "_LOD2"]:
			_batch_joinery(suffix)
	var address := String(get_parent().name).trim_prefix("desk_slot_")
	if address.is_valid_int():
		($nameplate/Inscription as Label3D).text = "F O L I O    /    " + address
	($nameplate as Node3D).scale = Vector3.ONE * NAMEPLATE_SCALE
	# The shader filters the unmipmapped card at distance and oblique angles.
	(monitor_surface.material_override as ShaderMaterial).set_shader_parameter("card", _card.get_texture())
	monitor_surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Every approach captures the room again. The city starts over 130 m away, past
	# the probe's 22 m reach, so drawing it six times only stalls that frame.
	_probe.cull_mask &= ~District.DISTRICT_LAYER
	_bulb.shadow_caster_mask = 3
	_bulb.distance_fade_enabled = true
	_bulb.distance_fade_length = 4.0
	# Each moving part is authored with its origin on the matching socket.
	var sockets := {"SM_Shade": LAMP, "SM_Pennant": FLAG, "SM_Mug": MUG}
	var lod_pieces: Dictionary[String, Array] = {}
	for part in $Folio.get_children():
		var name_str := String(part.name)
		var piece := name_str.get_slice("_LOD", 0)
		if part is MeshInstance3D:
			var lod := part as MeshInstance3D
			_lod_ranges[lod] = Vector2(lod.visibility_range_begin, lod.visibility_range_end)
			if room_gi:
				lod.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
			if not lod_pieces.has(piece):
				lod_pieces[piece] = []
			lod_pieces[piece].append(part)
		if sockets.has(piece):
			var socket: NodePath = sockets[piece]
			part.reparent(get_node(socket), false)
			(part as Node3D).transform = Transform3D.IDENTITY
	# Only one LOD per desk piece casts shadows; duplicate LODs multiply shadow draw calls.
	# The moving brass status pennant and flat nameplate never cast room shadows so
	# status changes do not invalidate cached shadow maps across the studio.
	for piece: String in lod_pieces:
		var group: Array = lod_pieces[piece]
		if piece == "SM_Pennant" or piece == "SM_Plate":
			for item: MeshInstance3D in group:
				item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				if piece == "SM_Plate":
					item.scale = Vector3.ONE * NAMEPLATE_SCALE
			continue
		if group.size() <= 1:
			continue
		var caster: MeshInstance3D = null
		for item: MeshInstance3D in group:
			if String(item.name).ends_with("_LOD2"):
				caster = item
		if not caster:
			var first: MeshInstance3D = group[0]
			caster = first
		for item: MeshInstance3D in group:
			item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if item == caster else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_session = get_node_or_null("/root/Session") as SessionState
	if _session:
		_session.graphics.applied.connect(_apply_graphics)
		_apply_graphics(_session.graphics.preset)
	else:
		_bulb.distance_fade_begin = 12.0


func _apply_graphics(preset: String) -> void:
	_low = preset == "low"
	_ultra = preset == "ultra"
	_reduced = preset in ["low", "medium"]
	# Keep the highlight stable as the close shadow switches on and off.
	_bulb.light_size = 0.035 if _ultra and get_parent().has_meta(&"parquet_mask") else 0.0
	_bulb.distance_fade_begin = 8.0 if _low else 22.0 if _ultra else 12.0
	_probe.visible = _close and not _low
	_bulb.shadow_enabled = _close and not _low
	# Scaling every authored bound by one factor keeps adjacent LODs seamless.
	var lod_scale := ULTRA_LOD_SCALE if _ultra else 1.0
	for lod: MeshInstance3D in _lod_ranges:
		var authored := _lod_ranges[lod]
		lod.visibility_range_begin = authored.x * lod_scale
		lod.visibility_range_end = authored.y * lod_scale
	_resize_card()
	_set_floor_shadow()


# Static pendants were baked without the desks. Darken only the parquet albedo,
# independently of the close bulb, the active mesh LOD and station occupancy.
func _set_floor_shadow() -> void:
	if _ultra and not _floor_shadow and get_parent().has_meta(&"parquet_mask"):
		_floor_shadow = Decal.new()
		_floor_shadow.size = Vector3(3.2, 0.05, 3.2)
		_floor_shadow.cull_mask = get_parent().get_meta(&"parquet_mask")
		_floor_shadow.texture_albedo = load("res://worlds/meridian/desk/floor_shadow.res")
		add_child(_floor_shadow)
	elif not _ultra and _floor_shadow:
		_floor_shadow.free()
		_floor_shadow = null


func _exit_tree() -> void:
	if _session and _session.graphics.applied.is_connected(_apply_graphics):
		_session.graphics.applied.disconnect(_apply_graphics)


func _process(_delta: float) -> void:
	# Include the standing approach, with hysteresis below half the narrowest
	# bay spacing. The live terminal has its own viewport and is never resized.
	var eye := get_viewport().get_camera_3d()
	var radius := 1.98 if _close else 1.75
	var close := eye != null and eye.global_position.distance_squared_to(monitor_surface.global_position) < radius * radius
	if close == _close:
		return
	_close = close
	_probe.visible = close and not _low
	_bulb.shadow_enabled = close and not _low
	_resize_card()


# High and Ultra keep every idle card at reading resolution. It renders once
# per change, so the only cost is texture memory.
func _resize_card() -> void:
	var size := _card.size_2d_override if _close or not _reduced else _card.size_2d_override / 4
	if _card.size == size:
		return
	_card.size = size
	_card.render_target_update_mode = SubViewport.UPDATE_ONCE
