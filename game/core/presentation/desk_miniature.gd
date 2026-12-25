extends Node3D

var reply := preload("res://characters/reply_turn.gd").new()

const Cast = preload("res://characters/cast/cast.gd")
const Sculpt = preload("miniature_sculpt.gd")
const SEAT := Vector3(0, -.44, -.12)
const SIZE := .26
const CENTER_HEIGHT := (.022 - SEAT.y) * SIZE # Blotter thickness plus seat to gaze centre.
## Low/Medium/High draw distance. Pointer.hit() keeps this reach on every preset.
const DRAW_DISTANCE := 8.0
const ULTRA_DRAW_DISTANCE := 28.0
const NOD_DURATION := 0.42

var species: StringName
var _head: MeshInstance3D
var _eyes: MeshInstance3D
var _mouth: MeshInstance3D
var _smile: MeshInstance3D
var _voice := 0.0
var _width := 0.0
var _aim := Vector2.ZERO
var _look := Vector2.ZERO
var _has_attention := false
var _near := false
var _listening := false
var _nod := 0.0
var _prepare := 0.0
var _tilt := 0.0
var _lean := 0.0
var _roll := 0.0
var _work_blend := 0.0
var _eye_y := 0.0
var _eye_open := 1.0
var _arms_ready := false
var _reduced := false
var _hands: Array[MeshInstance3D] = []
var _sleeves: Array[MeshInstance3D] = []
var _selection: MeshInstance3D
var _signal := StandardMaterial3D.new()
var _parts: Dictionary[String, Mesh]
var _time := 0.0
var _working := false
var _asking := false
var _done := false
var _rest := false
var _moving := false
var _draw_distance := DRAW_DISTANCE


func _init(id: StringName, key: String) -> void:
	species = id
	_time = (key.hash() % 997) * .01
	scale = Vector3.ONE * SIZE
	var kit := Sculpt.new().accessories()
	_part(self, "Laptop", kit.Laptop, SEAT)
	_selection = _part(self, "Selection", kit.Selection, SEAT)
	_signal.emission_enabled = true
	_part(self, "Signal", kit.Signal, SEAT).material_override = _signal
	_parts = Sculpt.new().sheep() if id == &"sheep" else Sculpt.new().build(id)
	_part(self, "Body", _parts.Body, SEAT)
	_head = _part(self, "Head", _parts.Head, Vector3.ZERO)
	var depth: float = Cast.EYE_DEPTH.get(id, .17)
	_eyes = _part(_head, "Eyes", _parts.Eyes, Vector3(0, 0, depth))
	_mouth = _part(_head, "Mouth", _parts.Jaw, Cast.jaw_offset(id))
	if id != &"penguin":
		_smile = _part(_head, "Smile", _parts.Smile, _mouth.position)
		_mouth.visible = false
	for side: int in [-1, 1]:
		if id == &"herald":
			var wing := "Wing" + str(side)
			_part(_head, wing, _parts[wing], Vector3(.209 * side, .086, 0))
		var hand := "Hand" + str(side)
		_hands.append(_part(self, hand, _parts[hand], Vector3.ZERO))
		_sleeves.append(_part(self, "Sleeve" + str(side), _parts.Sleeve, Vector3.ZERO))


func _part(parent: Node3D, id: String, mesh: Mesh, at: Vector3) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.name = id
	part.mesh = mesh
	part.layers = 2
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	part.visibility_range_end = _draw_distance
	part.position = at
	parent.add_child(part)
	return part


func set_draw_distance(distance: float) -> void:
	_draw_distance = distance
	for part: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
		part.visibility_range_end = distance


func pose(member: Dictionary, selected: bool, stale: bool, reduced: bool) -> void:
	var was_done := _done
	_rest = stale or member.get("freshness", "live") != "live"
	_asking = not _rest and (member.get("needsYou", false) or member.get("attention") == "blocked")
	_working = not _rest and not _asking and member.get("attention") == "working"
	_done = not _rest and not _asking and member.get("attention") == "done"
	_selection.visible = selected
	if reduced or _rest or _working or _asking or (_done and not was_done):
		_prepare = 0.0
	_sync_eyes()
	set_speaking(_voice, _width)
	var color := Color("ff9744") if _asking else Color("61e9ce") if _working else Color("ffe3ae")
	_signal.albedo_color = Color("507476") if _rest else color
	_signal.emission = Color.BLACK if _rest else color
	_moving = not reduced and not _rest
	_reduced = reduced
	if reduced or _rest:
		reply.reset(self)
		_anchor_laptop()
		_nod = 0.0
		_tilt = 0.0
		_lean = 0.0
	set_process(_moving)
	if not _arms_ready or not _moving:
		_animate(_time if _moving else 0.0)


func set_attention(target_local: Vector3, distance: float) -> void:
	var direction := target_local - (SEAT + Vector3.UP * .5)
	var next_aim := Vector2(
		clampf(atan2(-direction.y, maxf(Vector2(direction.x, direction.z).length(), .01)), -.28, .24),
		clampf(atan2(direction.x, maxf(direction.z, .01)), -.55, .55),
	)
	var next_near := distance <= 2.5
	var changed := not _has_attention or not _aim.is_equal_approx(next_aim) or _near != next_near
	_aim = next_aim
	_has_attention = true
	_near = next_near
	if not _moving and changed:
		_animate(0.0)


func _sync_eyes() -> void:
	_eyes.mesh = _parts.Joy if _done and not _listening and _prepare <= 0.0 else _parts.Eyes


func set_listening(on: bool) -> void:
	if _listening == on:
		return
	_listening = on
	if on:
		_nod = 0.0
		_prepare = 0.0
	_sync_eyes()
	if not _moving:
		_animate(0.0)


func is_listening() -> bool:
	return _listening


func set_preparing(seconds: float) -> void:
	var next := 0.0 if (_reduced or _rest or _working or _asking or _listening or _voice > 0.035) else maxf(0.0, seconds)
	if is_equal_approx(_prepare, next):
		return
	_prepare = next
	_sync_eyes()
	if not _moving:
		_animate(0.0)


func is_preparing() -> bool:
	return _prepare > 0.0


func acknowledge_send() -> void:
	if _reduced or _rest:
		return
	_nod = NOD_DURATION
	if not _moving:
		_animate(0.0)


func mouth_position() -> Vector3:
	return _mouth.global_position


func set_speaking(amount: float, width := 0.0) -> void:
	_voice = clampf(amount, 0, 1)
	_width = clampf(width, -1, 1) if _voice > 0 else 0.0
	if _voice > 0.035 and _prepare > 0.0:
		_prepare = 0.0
		_sync_eyes()
	var opening := 0.0 if _rest else _voice
	Cast.pose_jaw(_mouth, species, opening, 0.0 if _rest else _width)
	if _smile:
		_smile.scale.y = Cast.FOCUS_SMILE if _working else 1.0
		Cast.blend_smile(_mouth, _smile, opening, Vector3.ONE if _asking else Vector3.ZERO)
	if not _moving:
		_animate(0.0)


func _ready() -> void:
	# Godot auto-enables _process on entry, even if pose ran off-tree.
	set_process(_moving)


func _process(delta: float) -> void:
	if _nod > 0.0:
		_nod = maxf(0.0, _nod - delta)
	if _prepare > 0.0:
		_prepare = maxf(0.0, _prepare - delta)
		if _prepare <= 0.0:
			_sync_eyes()
	if not is_visible_in_tree():
		return
	if reply.speaking or reply.engaged:
		reply.advance(self, species, delta)
		_anchor_laptop()
		if reply.engaged:
			set_attention(reply.focus, 1.0)
	_time += delta
	_animate(_time, delta)


func _anchor_laptop() -> void:
	var counter := Basis(Vector3.UP, -reply.yaw)
	for prop: Node3D in [$Laptop, _selection, $Signal]:
		prop.transform = Transform3D(counter, counter * SEAT)


func _animate(t: float, delta := 0.0) -> void:
	var active_work := _working and not _listening and not reply.engaged
	var preparing := _prepare > 0.0 and not _listening and not _asking and not _rest and not _reduced and not _working and _voice <= 0.035
	var engaged_work := active_work or (preparing and _nod <= 0.0)
	var snap := not _arms_ready or _reduced or _rest
	var rate := 1.0 if snap else (1.0 - exp(-delta * 10.0) if delta > 0.0 else 0.0)
	_work_blend = lerpf(_work_blend, 1.0 if engaged_work else 0.0, rate)
	var bounce := maxf(0, sin(4*t)) if _done and not _listening and not preparing and _nod <= 0.0 else 0.0
	var wave := sin(10*t) * smoothstep(.3, .9, sin(2*t)) if _asking and not _listening else 0.0
	var reading := .42 if species == &"pi" else .54
	var nod := reading if engaged_work else -.22 if _asking or _done else -.09
	var glance := .05 if engaged_work else .19
	var track := _has_attention and not _rest and (reply.engaged or _listening or _nod > 0.0 or _voice > 0.01 or (_near and not _working and not preparing and not _asking and not _done))
	var target := _aim if track \
		else Vector2(nod + .032*sin(t*4), glance*sin(t*1.7))
	_look = target if snap else (_look.lerp(target, rate) if delta > 0.0 else _look)
	var nod_pitch := 0.26 * sin(PI * (1.0 - _nod / NOD_DURATION)) if _nod > 0.0 and not _reduced and not _rest else 0.0
	var lean_target := 0.025 if _listening and not _reduced and not _rest else 0.0
	_lean = 0.0 if _reduced or _rest else (lerpf(_lean, lean_target, rate) if delta > 0.0 else _lean)
	var tilt_target := 0.09 if _listening and not _reduced and not _rest else 0.0
	_tilt = 0.0 if _reduced or _rest else (lerpf(_tilt, tilt_target, rate) if delta > 0.0 else _tilt)
	var roll_target := reply.tilt if reply.engaged else -.13 if _asking else _tilt + .055*sin(t*2)
	_roll = roll_target if snap else (lerpf(_roll, roll_target, rate) if delta > 0.0 else _roll)
	var pitch := _look.x + nod_pitch
	_head.position = SEAT + Vector3(0.0, .5 + reply.lift + .009*sin(t*3) + .034*bounce, _lean) + Cast.neck_shift(pitch, _look.y)
	_head.rotation = Vector3(pitch, _look.y, _roll)
	_eye_y = lerpf(_eye_y, -.012 if engaged_work else 0.0, rate)
	_eyes.position.y = _eye_y
	var open_target := Cast.FOCUS_EYES if engaged_work else 0.85 if _listening and not _rest else 1.0
	_eye_open = lerpf(_eye_open, open_target, rate)
	_eyes.scale.y = .16 if _rest else _eye_open * (1.0 - .92*smoothstep(.996, 1, sin(t*1.45)))
	_arm(0, -1, t, bounce, wave, engaged_work, active_work, delta, snap)
	_arm(1, 1, t, bounce, wave, engaged_work, active_work, delta, snap)
	_arms_ready = true


func _arm(index: int, side: int, t: float, bounce: float, wave: float, engaged_work: bool, active_work: bool, delta := 0.0, snap := false) -> void:
	var hand := _hands[index]
	var point := Vector3(.22*side, .115, .237)
	var raised := not _listening and _prepare <= 0.0 and (_done or (_asking and side == 1))
	if raised:
		point = Vector3((.289 + .021*wave)*side, .472 + .032*wave + .067*bounce, .223)
	elif engaged_work:
		var tap := .045*_work_blend*maxf(0, side*sin(19*t)) if active_work else 0.0
		point = Vector3(.111*side, .094 + tap, .333)
	var pitch := .2 if species == &"crab" else -.79
	var angle := Vector3(pitch, 0, side*(.29 + wave*.51)) if raised else Vector3.ZERO
	var target_pos := SEAT + point
	if hand.position.is_equal_approx(target_pos) and hand.rotation.is_equal_approx(angle):
		return
	var arm_rate := lerpf(12.0, 26.0, _work_blend) if engaged_work and not raised else 12.0
	var weight := 1.0 if snap else (1.0 - exp(-delta * arm_rate) if delta > 0.0 else 0.0)
	if weight <= 0.0:
		return
	hand.position = hand.position.lerp(target_pos, weight)
	hand.rotation = hand.rotation.lerp(angle, weight)
	var cur := hand.position - SEAT
	var shoulder := Vector3(.141*side, .213, .053)
	var axis := cur - shoulder
	var basis := Basis(Quaternion(Vector3.BACK, axis.normalized()))
	basis.z *= (axis.length() + .026) / .15
	_sleeves[index].transform = Transform3D(basis, SEAT + (shoulder + cur)*.5)
