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


func recenter(sit: bool) -> void:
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
