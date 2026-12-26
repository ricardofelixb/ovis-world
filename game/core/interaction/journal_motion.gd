extends Control

signal returned
signal cue(sound: String)

const SessionState = preload("res://core/session.gd")
const Pages = preload("journal_pages.gd")
const Notebook = preload("res://core/presentation/notebook.gd")
var closing := false
var _session: SessionState
var _eye: Camera3D
var _pages: Pages
var _haze := ShaderMaterial.new()
var _picture := TextureRect.new()
var _stage := SubViewport.new()
var _lens := Camera3D.new()
var _source: Node3D
var _book: Node3D
var _cover: Node3D
var _start := Transform3D.IDENTITY
var _progress := 0.0


func setup(session: SessionState, eye: Camera3D, pages: Pages) -> void:
	_session = session
	_eye = eye
	_pages = pages
	set_process(false)
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var shade := ColorRect.new()
	_haze.shader = preload("held_card.gdshader")
	shade.material = _haze
	for item: Control in [shade, _picture]:
		add_child(item)
		item.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(_stage)
	_stage.own_world_3d = true
	_stage.transparent_bg = true
	_stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_picture.texture = _stage.get_texture()
	_stage.add_child(_lens)
	_lens.near = 0.01
	_lens.environment = Environment.new()
	_lens.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_lens.environment.ambient_light_color = Color("f4e9dc")
	_lens.environment.ambient_light_energy = 0.62
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-30, -28, 0)
	light.light_color = Color("ffe1bb")
	_stage.add_child(light)


func pick_up(station: Notebook) -> void:
	closing = false
	_progress = 0.0
	_pages.fit()
	if station:
		_source = station.book
		_book = _source.duplicate() as Node3D
		for node in _book.find_children("*", "MeshInstance3D", true, false):
			(node as MeshInstance3D).material_overlay = null
		_stage.add_child(_book)
		_cover = _book.get_node("Hinge") as Node3D
		_start = _eye.get_camera_transform().affine_inverse() * _source.global_transform
		_source.hide()
		var dye := Color("783423") if station.shared_edition else Color("174942")
		_pages.bind_cover(dye)
	_lens.fov = _eye.fov
	# An off-screen journal comes up from below the player's hands.
	if not station or not _eye.is_position_in_frustum(_source.global_position) or _start.origin.length() > 5:
		_start = Transform3D(Basis(Vector3.RIGHT, -0.55), Vector3(0.1, -0.6, -0.44))
	cue.emit("paper")
	set_process(true)
	_process(0)


func put_back() -> void:
	closing = true
	cue.emit("paper")
	set_process(true)
	_process(0)


func turn(direction: int) -> void:
	cue.emit("paper")
	if not _session.reduced_motion:
		_pages.turn(direction)


func _process(delta: float) -> void:
	_progress = clampf(_progress + delta / (-0.46 if closing else 0.64), 0, 1)
	if _session.reduced_motion:
		_progress = 0 if closing else 1
	var reach := smoothstep(0.0, 0.72, _progress)
	var opened := smoothstep(0.44, 0.94, _progress)
	_haze.set_shader_parameter("amount", reach)
	_pages.modulate.a = smoothstep(0.78, 1.0, _progress)
	_picture.visible = _progress < 1 and _book != null
	_stage.render_target_update_mode = SubViewport.UPDATE_ALWAYS if _picture.visible else SubViewport.UPDATE_DISABLED
	if _picture.visible and size.y > 0:
		_stage.size = Vector2i(size)
		var height := _pages.size.y * _pages.scale.y / size.y
		var depth := 0.144 / (tan(deg_to_rad(_lens.fov) / 2) * height) + 0.016 + sin(opened * PI) * 0.11
		var width := lerpf(1.0, _pages.size.aspect() / 1.5, opened)
		var end := Transform3D(Basis.IDENTITY, Vector3(0.107 * opened * width, 0, -depth))
		_book.transform = _start.interpolate_with(end, reach)
		_book.position.y += sin(PI * reach) * 0.10
		_book.scale.x *= width
		_book.rotate_object_local(Vector3.BACK, -0.12 * sin(PI * reach))
		_cover.rotation.y = -PI * opened
		_picture.modulate.a = 1.0 - smoothstep(0.94, 1.0, _progress)
	if closing and _progress <= 0:
		set_process(false)
		if is_instance_valid(_source):
			_source.show()
		if _book:
			_book.queue_free()
		_book = null
		_source = null
		closing = false
		returned.emit()
	elif _progress >= 1 and not closing:
		set_process(false)
