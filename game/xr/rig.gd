extends XROrigin3D

## Under the shared user, alongside (not instead of) its desktop camera.
## Read the sampled fields only while input_active. Never replay a held action.
signal cancelled

const STANDING := 1.65
const SEATED := 1.2

var eye := XRCamera3D.new()
var left := Hand.new()
var right := Hand.new()
var seated := false
var input_active := false
var interactive := true
var tracking := false
var focused := false
var cover := MeshInstance3D.new()
var _notice := Label3D.new()
var _shade := StandardMaterial3D.new()
var _calibrated := false
var _fade := 0.0


class Hand extends XRController3D:
	var stick := Vector2.ZERO
	var trigger := 0.0
	var grip := 0.0
	var stick_click := false
	var primary := false # X / A
	var secondary := false # Y / B

	func tracked() -> bool:
		return get_has_tracking_data() and get_pose().tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_HIGH

	func read(enabled: bool) -> void:
		stick = get_vector2(&"stick") if enabled else Vector2.ZERO
		trigger = get_float(&"trigger") if enabled else 0.0
		grip = get_float(&"grip") if enabled else 0.0
		stick_click = enabled and is_button_pressed(&"stick_click")
		primary = enabled and is_button_pressed(&"primary")
		secondary = enabled and is_button_pressed(&"secondary")

	func neutral() -> bool:
		return stick.length() < 0.15 and trigger < 0.1 and grip < 0.1 and not (stick_click or primary or secondary)


func _ready() -> void:
	eye.near = 0.03
	eye.far = 5000
	add_child(eye)
	eye.make_current()
	left.tracker = &"left_hand"
	right.tracker = &"right_hand"
	for hand: Hand in [left, right]:
		hand.pose = &"aim"
		add_child(hand)
	# Canvas layers are not a stereo fade. Cover both frusta, even at close range.
	var quad := QuadMesh.new()
	quad.size = Vector2(8, 8)
	_shade.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_shade.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shade.no_depth_test = true
	_shade.disable_fog = true
	_shade.render_priority = 125
	_shade.albedo_color = Color.BLACK
	cover.mesh = quad
	cover.material_override = _shade
	cover.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cover.position.z = -1.1
	eye.add_child(cover)
	_notice.text = "Waiting for tracking"
	_notice.pixel_size = 0.0006
	_notice.no_depth_test = true
	_notice.render_priority = 127
	_notice.outline_size = 0
	cover.add_child(_notice)


func update_view(valid: bool, has_focus: bool) -> void:
	tracking = valid
	focused = valid and has_focus
	if valid and not _calibrated:
		recenter(seated)
	sample(focused and interactive)
	fade(_fade)


func fade(alpha: float) -> void:
	_fade = alpha
	cover.visible = not tracking or alpha > 0
	_notice.visible = not tracking
	_shade.albedo_color = Color(Color.BLACK, alpha if tracking else 1.0)


func recenter(sit: bool) -> void:
	_calibrated = true
	seated = sit
	# Move the tracking space, not the headset. Preserve head tilt and future lean.
	basis = Basis(Vector3.UP, -eye.rotation.y)
	position = Vector3.UP * (SEATED if seated else STANDING) - basis * eye.position


func sample(available: bool) -> void:
	var was_active := input_active
	input_active = available and left.tracked() and right.tracked()
	left.read(input_active)
	right.read(input_active)
	if input_active and not was_active and not (left.neutral() and right.neutral()):
		input_active = false
		left.read(false)
		right.read(false)
	if was_active and not input_active:
		cancelled.emit()
