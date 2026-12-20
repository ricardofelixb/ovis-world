extends SubViewport

# All three banks of desks face the same 48 m curtain wall.
const WALL_Z := -7.0
const GLASS_LAYER := 1 << 3
const MAX_WIDTH := 1280
var _camera := Camera3D.new()
@onready var _glass := get_parent() as MeshInstance3D


func _ready() -> void:
	# Keep the office in linear light. The player's view applies exposure,
	# glow and tone mapping once, after combining reflection and transmission.
	use_hdr_2d = true
	disable_3d = false
	positional_shadow_atlas_size = 0
	mesh_lod_threshold = 2.5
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
	_glass.layers = GLASS_LAYER
	var material := _glass.get_active_material(0).duplicate() as ShaderMaterial
	material.set_shader_parameter(&"office", get_texture())
	material.set_shader_parameter(&"reflect_office", true)
	_glass.material_override = material
	RenderingServer.frame_pre_draw.connect(_align)
	_align()


func _align() -> void:
	var view := _glass.get_viewport()
	var eye := view.get_camera_3d()
	if not eye or not _glass.is_visible_in_tree():
		render_target_update_mode = UPDATE_DISABLED
		return
	var dimensions := view.get_visible_rect().size
	if dimensions.x < 2 or dimensions.y < 2:
		return
	var target := Vector2i((dimensions * minf(MAX_WIDTH / dimensions.x, 1.0)).round())
	if size != target:
		size = target
	var pose := eye.get_camera_transform()
	pose.origin.z = 2.0 * WALL_Z - pose.origin.z
	# Restore a right-handed camera. The shader reverses screen X.
	pose.basis = Basis(-pose.basis.x.bounce(Vector3.BACK),
		pose.basis.y.bounce(Vector3.BACK), pose.basis.z.bounce(Vector3.BACK))
	_camera.global_transform = pose
	_camera.keep_aspect = eye.keep_aspect
	_camera.fov = eye.fov
	render_target_update_mode = UPDATE_ALWAYS


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_align)
	_glass.material_override = null
	_glass.layers = 1
