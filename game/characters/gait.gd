extends RefCounted

## Distance drives both the body and the feet. A supporting foot travels
## backwards in local space at exactly the speed of the forward motion.
var step := 0.25
var speed := 1.46
var height := 0.045
var _lift := 0.064
var _roll := 0.075
var _bounce := 0.023
var _sway := 0.018
var _reach := 0.0
var _beat := 0.0
var body := Transform3D.IDENTITY
var standing := 0.0
var swing := 0.0
var spring := 0.0
var tuck := 0.0
## Climbing only: each sole's offset in the frame the body moves in.
var climbing := PackedVector3Array()
var grab := 0.0
var ledge := Vector3.ZERO
## How far a sole can leave its place under the body before the leg runs out.
var _leg := 0.0


func _init(species: StringName) -> void:
	match species:
		&"sheep":
			height = 0.105
			_bounce = 0.035
			_lift = 0.083
		&"penguin":
			step = 0.21
			speed = 1.2
			_roll = 0.15
			_sway = 0.04
		&"crab":
			height = 0.0
			step = 0.185
			speed = 1.32
			_lift = 0.04
			_bounce = 0.012
			_roll = 0.045
		&"bot":
			_roll = 0.032
			_lift = 0.08
			_sway = 0.01
		&"herald":
			step = 0.27
			_bounce = 0.04
			_lift = 0.09
		&"arch":
			speed = 1.62
			step = 0.28
			_roll = 0.052
		&"pi":
			_roll = 0.1
			_bounce = 0.03
	_leg = height + 0.035


# The feet stay where they are planted while the body moves over them.
func climb(pose: Transform3D, stand: float, feet: PackedVector3Array, edge: Vector3, hold: float) -> void:
	body = pose
	standing = stand
	climbing = feet
	ledge = edge
	grab = hold
	swing = 0.0
	spring = 0.0
	tuck = 0.0
	_reach = 0.0


func stride(distance: float, length: float) -> void:
	climbing = PackedVector3Array()
	grab = 0.0
	standing = 1.0
	tuck = 0.0
	var weight := smoothstep(0, step, minf(distance, length - distance))
	_beat = distance / step
	_reach = weight
	swing = cos(PI * _beat) * weight
	var rock := sin(PI * _beat) * weight
	spring = absf(rock)
	body = Transform3D(Basis.from_euler(Vector3(0.085 * weight, -0.06 * swing, -_roll * rock)),
		Vector3(_sway * rock, height + _bounce * spring, 0))


func hop(amount: float, arc: float, land := 0.0) -> void:
	climbing = PackedVector3Array()
	grab = 0.0
	standing = amount
	tuck = arc
	swing = 0.0
	spring = arc
	_reach = 0.0
	var crouch := minf(0.026, height * 0.5) * land
	body = Transform3D(Basis(Vector3.RIGHT, 0.13 * arc + 0.09 * land), Vector3.UP * (height * amount - crouch))


# One half cycle planted, one swinging past the other foot. Compensate for
# the torso's lean and rise so the supporting sole holds its world position.
func foot(side: int, sole: Vector3) -> Transform3D:
	if climbing:
		var level := body.affine_inverse() * Transform3D(Basis.IDENTITY, sole + climbing[int(side > 0)])
		level.origin = sole + (level.origin - sole).limit_length(_leg)
		return level
	var phase := fposmod(_beat + (1 if side < 0 else 0), 2.0)
	var air := maxf(0, phase - 1.0)
	var lift := sin(PI * air)
	var z := 0.5 - phase + 2.0 * smoothstep(0, 1, air)
	var pitch := (0.24 * sin(TAU * air) + 0.08 * lift) * _reach
	var offset := Vector3(0, (_lift * lift + absf(pitch) * 0.08) * _reach + 0.055 * tuck,
		step * z * _reach + 0.055 * tuck)
	var target := Transform3D(Basis(Vector3.RIGHT, pitch), sole + offset)
	return body.affine_inverse() * target
