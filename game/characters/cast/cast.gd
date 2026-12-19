extends Node3D

const Sculpt = preload("sculpt.gd")
const EYE_DEPTH: Dictionary[StringName, float] = {&"bot": .194, &"crab": .173, &"penguin": .192, &"arch": .177, &"herald": .164, &"pi": .195}
const JAW_DEPTH: Dictionary[StringName, float] = {&"bot": .194, &"crab": .181, &"penguin": .19, &"arch": .177, &"herald": .174, &"pi": .188}
const SEAT_EYES = Vector3(0, .50, 0)
const FOCUS_EYES := .62
const FOCUS_SMILE := .60
var _species := &"bot"
var _mood := &"content"
var _reduced := false
var _voice := 0.0
var _time := 0.0
var _elapsed := 0.0
var _typing := 0.0
var _blink := 0.0
var _aim := Vector2.ZERO
var _reading := Vector2(.36, 0) # Down at the keys when staged without a desk.
var _look := Vector2.ZERO
var _parts: Dictionary[String, MeshInstance3D] = {}
var _head: MeshInstance3D

func set_species(value: StringName) -> void:
	if value in Sculpt.COLORS and value != _species:
		_species = value
		if is_node_ready():
			_build()

func set_mood(value: StringName) -> void:
	if value not in [&"stab", &"angry", &"happy", &"content"]:
		value = &"content"
	if value != _mood:
		_elapsed = 0
		_mood = value
		_typing = 0
	_refresh()

func set_typing(intensity: float) -> void:
	_typing = clampf(intensity, 0, 1) if not _reduced else 0.0

func set_attention(target_local: Vector3) -> void:
	var direction := target_local - SEAT_EYES
	_aim.x = clampf(atan2(-direction.y, direction.length()), -.20, .19)
	_aim.y = clampf(atan2(direction.x, maxf(direction.z, .01)), -.42, .42)
	if _mood != &"stab":
		_refresh()

static func jaw_offset(species: StringName) -> Vector3:
	# Keep Pi's mouth above the steep lower curve of the visor at both scales.
	var depth: float = JAW_DEPTH.get(species, .188)
	return Vector3(0, -.054 if species == &"pi" else -.072, depth)

func mouth_position() -> Vector3:
	var jaw: MeshInstance3D = _parts.Jaw
	return jaw.global_position


func set_speaking(amount: float) -> void:
	_voice = clampf(amount, 0, 1)
	_refresh()

func set_reduced_motion(enabled: bool) -> void:
	_reduced = enabled
	if enabled:
		_typing = 0
	set_process(not enabled)
	_refresh()

func _ready() -> void:
	# The monitor sits off-centre. Cache its near, lower corner in seat space.
	var screen := get_node_or_null("../../monitor_surface") as Node3D
	if screen:
		var line := to_local(screen.to_global(Vector3(.18, -.115, 0))) - SEAT_EYES
		_reading = Vector2(atan2(-line.y, line.length()), atan2(line.x, line.z))
	_time = randf_range(0, 10)
	_blink = randf_range(1, 5)
	set_process(not _reduced)
	_build()

func _build() -> void:
	# Freeing Head also frees its facial parts. Only iterate direct children.
	var parts := _parts.values()
	for child in get_children():
		if child in parts:
			child.free()
	_parts.clear()
	var meshes := Sculpt.new().build(_species)
	_attach("Head", meshes.Head, self)
	_head = _parts.Head
	for key: String in meshes:
		if key == "Head":
			continue
		if key in ["Cuff", "Sleeve"]:
			for side: int in [-1,1]:
				_attach(key + str(side), meshes[key], self)
		else:
			var facial := key in ["Eyes", "Jaw", "Smile", "Joy", "Wing-1", "Wing1"]
			var parent: Node3D = _head if facial else self
			_attach(key, meshes[key], parent)
	_pose(0)

func _attach(key: String, mesh: Mesh, parent: Node3D) -> void:
	var part := MeshInstance3D.new()
	part.name = key
	part.mesh = mesh
	part.layers = 2
	if key in ["Eyes", "Jaw", "Smile", "Joy"]:
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(part)
	_parts[key] = part

func _refresh() -> void:
	if _reduced and is_node_ready():
		_pose(0)

func _process(delta: float) -> void:
	_elapsed += delta
	if not is_visible_in_tree():
		return
	_time += delta
	_blink -= delta
	if _blink < -.18:
		_blink = randf_range(2.4, 6.2)
	_pose(delta)

func _pose(delta: float) -> void:
	var t := 0.0 if _reduced else _time
	var working := _mood == &"stab"
	var asking := _mood == &"angry"
	var joy := 0.0
	if _mood == &"happy":
		joy = 1.0 if _reduced else smoothstep(0,.19,_elapsed) * (1 - smoothstep(.8,1.34,_elapsed))
	var bob := sin(t*2.3) * .004 + joy * (.018 + .012*sin(12*_elapsed))
	var glance := _aim
	if working:
		glance = _reading
		if not _reduced:
			glance.y += .048 * sin(2.7*t)
			glance.x += .045 * smoothstep(.5, .96, sin(1.8*t))
	elif not asking and not _reduced:
		glance.y += .13 * smoothstep(.8,.99,sin(t*1.2))
	# The eyes pick up the next line before the head follows.
	_look = glance if delta == 0 else _look.lerp(glance, 1 - exp(-delta*8))
	_head.position = SEAT_EYES + Vector3.UP * bob
	_head.rotation = Vector3(_look.x - joy*.08, _look.y, -.11 if asking else .046*sin(t*1.5))
	_expression(glance, joy, asking, working)
	for side: int in [-1,1]:
		if _species == &"herald":
			var wing: MeshInstance3D = _parts["Wing"+str(side)]
			wing.position = Vector3(side*.209,.086,0)
			wing.rotation.z = side * (.018*sin(3*t) - joy*.23*sin(16*t))
		_arm(side, working, asking, joy, t, delta)

func _expression(glance: Vector2, joy: float, asking: bool, working: bool) -> void:
	var blink := 0.0 if _reduced else 1.0 - smoothstep(0,.09,absf(_blink+.09))
	var eyes: MeshInstance3D = _parts.Eyes
	eyes.visible = joy < .55
	_parts.Joy.visible = not eyes.visible
	eyes.position = Vector3(glance.y*.026,-glance.x*.035,EYE_DEPTH[_species])
	_parts.Joy.position = eyes.position
	eyes.scale.y = (1 - .94*blink) * (FOCUS_EYES if working else 1.0 if asking else .85)
	var jaw: MeshInstance3D = _parts.Jaw
	jaw.position = jaw_offset(_species)
	if _species == &"penguin":
		jaw.rotation.x = .62*_voice
	else:
		var smile: MeshInstance3D = _parts.Smile
		smile.position = jaw.position
		smile.scale.y = FOCUS_SMILE if working else .9 + joy*.65
		jaw.visible = _voice > .035 or asking
		smile.visible = not jaw.visible
		jaw.scale = Vector3(.7 + .3*_voice, .4 + .6*_voice, 1)

func _arm(side: int, working: bool, asking: bool, joy: float, t: float, delta: float) -> void:
	var suffix := str(side)
	var hand: MeshInstance3D = _parts["Hand" + suffix]
	var point := Vector3(.185*side,.166,.163)
	var lift := joy
	if working:
		var tap := 0.0 if _reduced else .031*smoothstep(0,.2,_typing)*maxf(0,sin(19*t)*side)
		point = Vector3(.112*side,.165+tap,.30)
	elif asking and side == 1:
		lift = 1.0
		if not _reduced:
			lift = smoothstep(0,.28,_elapsed) * (1 - .28*smoothstep(1.1,1.57,_elapsed))
	var wave := 0.0 if _reduced else sin(_elapsed*14) * (1-smoothstep(.68,1.10,_elapsed))
	point = point.lerp(Vector3((.266+.027*wave)*side,.436+.03*wave,.219),lift)
	var weight := 1.0 if delta == 0 else 1 - exp(-delta*(36 if working else 15))
	var pitch := .22 if _species == &"crab" else -.81
	var angle := Vector3(pitch*lift,0,side*lift*(.27+wave*.45))
	# Leave settled joints alone at idle and between keyboard bursts.
	if hand.position.is_equal_approx(point) and hand.rotation.is_equal_approx(angle):
		return
	hand.position = hand.position.lerp(point, weight)
	hand.rotation = hand.rotation.lerp(angle,weight)
	var shoulder := Vector3(.149*side,.25,.02)
	var elbow := shoulder.lerp(hand.position,.5) + Vector3(.043*side,-.057,-.013)
	_link(_parts["Sleeve"+suffix], shoulder, elbow)
	_link(_parts["Cuff"+suffix], elbow, hand.position)

func _link(part: MeshInstance3D, a: Vector3, b: Vector3) -> void:
	var axis := b - a
	var basis := Basis(Quaternion(Vector3.BACK, axis.normalized()))
	basis.z *= (axis.length()+.045) / .15
	part.transform = Transform3D(basis,(a+b)*.5)
