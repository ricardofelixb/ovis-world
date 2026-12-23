extends Node

const SessionState = preload("res://core/session.gd")
const ROOM := AABB(Vector3(-30, 0, -7), Vector3(48, 4.2, 14))
const GLASS_LAYER := 1 << 3
const WEST_FRAME_LAYER := 1 << 4
# Past the 20 layers every other camera and probe draws. Each wall has its own.
const MASK_LAYER := 1 << 20
const WEST_X := -29.475
const SMOKE := 1
const PIXEL_BUDGET := 1920.0 * 1080
var _walls: Array[Wall] = []
@onready var _glass := get_parent() as MeshInstance3D
@onready var _pause := _glass.get_node("../Pause") as MeshInstance3D
@onready var _frame := _glass.get_node("../Curtainwall") as MeshInstance3D
@onready var _packed_frame := _frame.mesh
@onready var _session := get_node_or_null("/root/Session") as SessionState
@onready var _gi := _glass.get_node("../../NightGI") as LightmapGI
var _west_frame := MeshInstance3D.new()


func _ready() -> void:
	# Panorama batches the north and east panes with the roof and outer west glass.
	var clear := _glass.get_active_material(0).duplicate() as ShaderMaterial
	clear.set_shader_parameter(&"reflect_office", true)
	clear.set_shader_parameter(&"office", _capture(_glass, Vector3.BACK,
		AABB(ROOM.position, Vector3(48, 4.2, 0))))
	clear.set_shader_parameter(&"east_office", _capture(_glass, Vector3.LEFT,
		AABB(Vector3(18, 0, -7), Vector3(0, 4.2, 14))))

	# The west room sees the smoked inner pane, not the wall behind it.
	# Override only the glass surface; surface 0 is the bronze frame.
	_split_west_frame()
	var tint := (_pause.get_active_material(SMOKE) as StandardMaterial3D).albedo_color
	var smoked := _glass.get_active_material(0).duplicate() as ShaderMaterial
	smoked.set_shader_parameter(&"reflect_office", true)
	smoked.set_shader_parameter(&"smoke", tint)
	smoked.set_shader_parameter(&"office", _capture(_pause, Vector3.RIGHT,
		AABB(Vector3(WEST_X, 0, -6.96), Vector3(0, 4.2, 13.92))))
	_glass.layers = GLASS_LAYER
	_pause.layers = GLASS_LAYER
	_glass.material_override = clear
	_pause.set_surface_override_material(SMOKE, smoked)
	RenderingServer.frame_pre_draw.connect(_align)
	_align()


# The packed curtain wall spans all three sides. Only the posts behind the
# smoke obstruct its virtual eye. Keep the continuous sill and distant frames.
func _split_west_frame() -> void:
	var inside := ArrayMesh.new()
	var outside := ArrayMesh.new()
	for surface in _packed_frame.get_surface_count():
		var arrays := _packed_frame.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var room := PackedInt32Array()
		var west := PackedInt32Array()
		for i in range(0, indices.size(), 3):
			var a := indices[i]
			var b := indices[i + 1]
			var c := indices[i + 2]
			var behind := vertices[a].x < WEST_X and vertices[b].x < WEST_X and vertices[c].x < WEST_X
			var target := west if behind else room
			target.append(a)
			target.append(b)
			target.append(c)
		for mesh: ArrayMesh in [inside, outside]:
			arrays[Mesh.ARRAY_INDEX] = west if mesh == outside else room
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_material(surface, _packed_frame.surface_get_material(surface))
	_set_frame_mesh(inside)
	_west_frame.mesh = outside
	_west_frame.layers = WEST_FRAME_LAYER
	_frame.add_child(_west_frame)


func _set_frame_mesh(mesh: Mesh) -> void:
	_frame.mesh = mesh
	# Changing the mesh drops the instance's atlas binding. Reapply the active
	# day or night bake on a live toggle, not while the room is unloading.
	if is_instance_valid(_gi) and _gi.is_inside_tree():
		_gi.set_light_data(_gi.light_data)


func _capture(mesh: MeshInstance3D, normal: Vector3, bounds: AABB) -> ViewportTexture:
	var wall := Wall.new(mesh, normal, bounds, MASK_LAYER << _walls.size())
	_walls.append(wall)
	add_child(wall)
	return wall.get_texture()


func _align() -> void:
	var view := get_viewport()
	var eye := view.get_camera_3d()
	var dimensions := view.get_visible_rect().size
	if not eye or dimensions.x < 2 or dimensions.y < 2:
		for wall in _walls:
			wall.disable()
		return
	# Scale both axes together and truncate to stay within the per-wall budget.
	var scale := minf(sqrt(PIXEL_BUDGET / (dimensions.x * dimensions.y)), 1.0)
	var target := Vector2i(dimensions * scale).maxi(2)
	var frustum := eye.get_frustum()
	var pose := eye.get_camera_transform()
	var monitor := _session.graphics.focused_monitor() if _session else null
	for wall in _walls:
		if wall.windows_visible(frustum, pose):
			wall.mirror(eye, pose, target)
			wall.mask(monitor, pose.origin)
		else:
			wall.disable()


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_align)
	_glass.material_override = null
	_glass.layers = 1
	if is_instance_valid(_frame):
		_set_frame_mesh(_packed_frame)
		_west_frame.free()
	if is_instance_valid(_pause):
		_pause.set_surface_override_material(SMOKE, null)
		_pause.layers = 1


class Wall extends SubViewport:
	# The glass blurs 0.8 texels around each pixel. The bezel and this inset keep
	# that blur off the mask, down to a 720p window, within this reach and angle.
	const MASK_INSET := 0.012
	const MASK_REACH := 1.6
	const MASK_FACING := 0.6
	var _camera := Camera3D.new()
	var _mask := MeshInstance3D.new()
	var _mesh: MeshInstance3D
	var _plane: Plane
	var _bounds: AABB

	func _init(mesh: MeshInstance3D, normal: Vector3, bounds: AABB, mask_layer: int) -> void:
		_mesh = mesh
		_plane = Plane(normal, bounds.get_center())
		_bounds = bounds.grow(0.01)
		# Keep the office in linear light. The player's view applies exposure,
		# glow and tone mapping once, after combining reflection and transmission.
		use_hdr_2d = true
		msaa_3d = MSAA_4X
		positional_shadow_atlas_size = 0
		mesh_lod_threshold = 2.5
		_camera.environment = Environment.new()
		_camera.environment.background_mode = Environment.BG_COLOR
		_camera.environment.background_color = Color.BLACK
		_camera.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		_camera.environment.ambient_light_color = Color("8aa3d6")
		_camera.environment.ambient_light_energy = 0.34
		_camera.attributes = CameraAttributesPractical.new()
		_camera.cull_mask = 3 if normal == Vector3.RIGHT else 3 | WEST_FRAME_LAYER
		_camera.cull_mask |= mask_layer
		add_child(_camera)
		var black := StandardMaterial3D.new()
		black.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		black.albedo_color = Color.BLACK
		_mask.mesh = QuadMesh.new()
		_mask.material_override = black
		_mask.layers = mask_layer
		_mask.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_mask.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		_mask.visible = false
		add_child(_mask)

	func disable() -> void:
		if render_target_update_mode != UPDATE_DISABLED:
			render_target_update_mode = UPDATE_DISABLED

	func windows_visible(frustum: Array[Plane], pose: Transform3D) -> bool:
		if _plane.distance_to(pose.origin) <= 0.0 or not _mesh.is_visible_in_tree():
			return false
		# Reject only when the entire wall lies outside a frustum plane.
		for plane in frustum:
			if plane.is_point_over(_bounds.get_support(-plane.normal)):
				return false
		return true

	func _reflect(pose: Transform3D) -> Transform3D:
		var normal := _plane.normal
		pose.origin -= 2.0 * _plane.distance_to(pose.origin) * normal
		# Restore a right-handed pose. The shader reverses screen X.
		pose.basis = Basis(-pose.basis.x.bounce(normal), pose.basis.y.bounce(normal), pose.basis.z.bounce(normal))
		return pose

	func mirror(eye: Camera3D, pose: Transform3D, target: Vector2i) -> void:
		if size != target:
			size = target
		pose = _reflect(pose)
		if _camera.global_transform != pose:
			_camera.global_transform = pose
			# Pre-draw runs after the normal transform flush. Submit this frame's pose now.
			_camera.force_update_transform()
		if _camera.keep_aspect != eye.keep_aspect:
			_camera.keep_aspect = eye.keep_aspect
		if _camera.fov != eye.fov:
			_camera.fov = eye.fov
		# A side mirror can look through two room lengths. Stop just past the far corner.
		var forward := -pose.basis.z
		var limit := maxf(50.0, forward.dot(ROOM.get_support(forward) - pose.origin) + 0.1)
		if not is_equal_approx(_camera.far, limit):
			_camera.far = limit
		if render_target_update_mode != UPDATE_ALWAYS:
			render_target_update_mode = UPDATE_ALWAYS

	# A focused monitor hides most of the glass. Its mirrored twin stands in front
	# of the reflected room, so the pixels it covers are never shaded.
	func mask(monitor: MeshInstance3D, from: Vector3) -> void:
		var covers := false
		if monitor and monitor.is_visible_in_tree() and monitor.mesh is QuadMesh:
			var to_eye := from - monitor.global_position
			var distance := to_eye.length()
			covers = distance < MASK_REACH and to_eye.dot(monitor.global_basis.z.normalized()) > MASK_FACING * distance
		if _mask.visible != covers:
			_mask.visible = covers
		if not covers:
			return
		var quad := _mask.mesh as QuadMesh
		var cover := (monitor.mesh as QuadMesh).size - Vector2.ONE * 2.0 * MASK_INSET
		if quad.size != cover:
			quad.size = cover
		var twin := _reflect(monitor.global_transform)
		if _mask.global_transform != twin:
			_mask.global_transform = twin
			_mask.force_update_transform()
