extends CanvasLayer

const SHADER = preload("motion_blur.gdshader")
const MAX_SHUTTER_SECONDS := 0.014
const MAX_BLUR_ANGLE := 0.06
const CUT_ANGLE := 0.75
const MIN_BLUR_ANGLE := 0.0012
const VELOCITY_SMOOTH := 26.0
const MIN_DELTA := 1.0 / 240.0
const MAX_DELTA := 1.0 / 20.0

var active_angle := 0.0
var _eye: Camera3D
var _prev_basis := Basis.IDENTITY
var _angular_velocity := Vector3.ZERO
var _has_prev := false
var _rect := ColorRect.new()
var _material := ShaderMaterial.new()


func _init() -> void:
	# Sit below HUD, reticle, captions, menus and fades so only the 3D view blurs.
	layer = -1


func setup(eye: Camera3D) -> void:
	_eye = eye
	_material.shader = SHADER
	_rect.material = _material
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rect.visible = false
	if not _rect.get_parent():
		add_child(_rect)
	reset()


func is_active() -> bool:
	return _rect.visible


func reset() -> void:
	_has_prev = false
	_angular_velocity = Vector3.ZERO
	active_angle = 0.0
	_rect.visible = false


func advance(delta: float, strength: int, allow: bool) -> void:
	if not allow or strength <= 0 or not _eye or not _eye.current or delta <= 0.0:
		reset()
		return
	var cur_basis := _eye.global_basis.orthonormalized()
	if not _has_prev:
		_prev_basis = cur_basis
		_angular_velocity = Vector3.ZERO
		_has_prev = true
		active_angle = 0.0
		_rect.visible = false
		return
	var delta_basis := (_prev_basis.transposed() * cur_basis).orthonormalized()
	_prev_basis = cur_basis
	var q := delta_basis.get_rotation_quaternion().normalized()
	if q.w < 0.0:
		q = -q
	var angle := q.get_angle()
	if angle > CUT_ANGLE:
		_angular_velocity = Vector3.ZERO
		active_angle = 0.0
		_rect.visible = false
		return
	var dt := clampf(delta, MIN_DELTA, MAX_DELTA)
	var sample := Vector3.ZERO
	if angle >= 0.00001:
		var axis := q.get_axis()
		if axis.is_finite() and axis.length_squared() >= 0.5:
			sample = axis.normalized() * (angle / dt)
	# Lightly smooth angular velocity so uneven mouse polling frames don't flicker blur.
	_angular_velocity = _angular_velocity.lerp(sample, 1.0 - exp(-VELOCITY_SMOOTH * dt))
	var speed := _angular_velocity.length()
	var shutter := MAX_SHUTTER_SECONDS * (float(strength) / 100.0)
	var blur_angle := minf(speed * shutter, MAX_BLUR_ANGLE)
	if blur_angle < MIN_BLUR_ANGLE:
		if sample == Vector3.ZERO and speed < 0.05:
			_angular_velocity = Vector3.ZERO
		active_angle = 0.0
		_rect.visible = false
		return
	var viewport := get_viewport()
	if not viewport:
		active_angle = 0.0
		_rect.visible = false
		return
	var view_size := viewport.get_visible_rect().size
	var aspect := view_size.x / maxf(view_size.y, 1.0)
	var tan_y := tan(deg_to_rad(_eye.fov) * 0.5)
	var tan_x := tan_y * aspect
	if _eye.keep_aspect == Camera3D.KEEP_WIDTH:
		tan_x = tan(deg_to_rad(_eye.fov) * 0.5)
		tan_y = tan_x / maxf(aspect, 0.001)
	_material.set_shader_parameter("shutter_basis", Basis(_angular_velocity / speed, blur_angle))
	_material.set_shader_parameter("tan_half_fov", Vector2(tan_x, tan_y))
	active_angle = blur_angle
	_rect.visible = true
