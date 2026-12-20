extends SubViewport

# All three banks of desks face the same 48 m curtain wall.
const WALL_Z := -7.0
const WINDOWS := AABB(Vector3(-30, 0, WALL_Z - 0.01), Vector3(48, 4.2, 0.02))
const GLASS_LAYER := 1 << 3
const PIXEL_BUDGET := 1920.0 * 1080
var _camera := Camera3D.new()
@onready var _glass := get_parent() as MeshInstance3D


func _ready() -> void:
	# Keep the office in linear light. The player's view applies exposure,
	# glow and tone mapping once, after combining reflection and transmission.
	use_hdr_2d = true
	msaa_3d = MSAA_4X
	positional_shadow_atlas_size = 0
	mesh_lod_threshold = 2.5
	_setup_camera()
	_glass.layers = GLASS_LAYER
	var material := _glass.get_active_material(0).duplicate() as ShaderMaterial
	material.set_shader_parameter(&"office", get_texture())
	material.set_shader_parameter(&"reflect_office", true)
	_glass.material_override = material
	RenderingServer.frame_pre_draw.connect(_align)
	_align()


func _setup_camera() -> void:
	_camera.environment = Environment.new()
	_camera.environment.background_mode = Environment.BG_COLOR
	_camera.environment.background_color = Color.BLACK
	_camera.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_camera.environment.ambient_light_color = Color("8aa3d6")
	_camera.environment.ambient_light_energy = 0.34
	_camera.attributes = CameraAttributesPractical.new()
	_camera.far = 50.0
	_camera.cull_mask = 3
	add_child(_camera)


func _windows_visible(eye: Camera3D) -> bool:
	if not eye or not _glass.is_visible_in_tree():
		return false
	# Reject only when the entire wall lies outside a frustum plane.
	for plane in eye.get_frustum():
		if plane.is_point_over(WINDOWS.get_support(-plane.normal)):
			return false
	return true


func _align() -> void:
	var view := _glass.get_viewport()
	var eye := view.get_camera_3d()
	var dimensions := view.get_visible_rect().size
	if dimensions.x < 2 or dimensions.y < 2 or not _windows_visible(eye):
		render_target_update_mode = UPDATE_DISABLED
		return
	# Scale both axes together and truncate to stay within the pixel budget.
	var scale := minf(sqrt(PIXEL_BUDGET / (dimensions.x * dimensions.y)), 1.0)
	var target := Vector2i(dimensions * scale).maxi(2)
	if size != target:
		size = target
	_mirror(eye)
	render_target_update_mode = UPDATE_ALWAYS


func _mirror(eye: Camera3D) -> void:
	var pose := eye.get_camera_transform()
	pose.origin.z = 2.0 * WALL_Z - pose.origin.z
	# Restore a right-handed camera. The shader reverses screen X.
	pose.basis = Basis(-pose.basis.x.bounce(Vector3.BACK),
		pose.basis.y.bounce(Vector3.BACK), pose.basis.z.bounce(Vector3.BACK))
	_camera.global_transform = pose
	# Pre-draw runs after the normal transform flush. Submit this frame's pose now.
	_camera.force_update_transform()
	_camera.keep_aspect = eye.keep_aspect
	_camera.fov = eye.fov


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_align)
	_glass.material_override = null
	_glass.layers = 1
