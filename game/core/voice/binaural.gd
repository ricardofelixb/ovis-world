extends RefCounted

# Analytic head shadow and interaural time difference for 24 kHz speech.
# Godot pans the stream at mix time. Keep both ears audible at the sides.
const MAX_DELAY := 14.0 # 0.58 ms
var _history := PackedFloat32Array()
var _write := 0
var _side := 0.0
var _low := 0.0


func apply(frames: PackedVector2Array, side: float) -> void:
	if _history.is_empty():
		_history.resize(16)
		_side = side
	# Slide the fractional delay across the window to avoid clicks on turns.
	var step := (side - _side) / frames.size()
	for i in frames.size():
		_side += step
		var mono := frames[i].x
		_history[_write] = mono
		var delay := absf(_side) * MAX_DELAY
		var whole := int(delay)
		var tap := _write - whole
		var far := lerpf(_history[tap & 15], _history[(tap - 1) & 15], delay - whole)
		_write = (_write + 1) & 15
		_low += 0.42 * (far - _low)
		far = lerpf(far, _low, 0.65 * absf(_side))
		frames[i] = Vector2(far, mono) if _side > 0 else Vector2(mono, far)
	_side = side
