extends Node3D

var reply := preload("res://characters/reply_turn.gd").new()

signal species_changed(species: StringName)

const Sculpt = preload("sculpt.gd")
const Vapour = preload("res://core/presentation/vapour.gd")
const EYE_DEPTH: Dictionary[StringName, float] = {&"bot": .194, &"crab": .160, &"penguin": .192, &"arch": .177, &"herald": .164, &"pi": .195}
const JAW_DEPTH: Dictionary[StringName, float] = {&"bot": .194, &"crab": .160, &"penguin": .19, &"arch": .177, &"herald": .174, &"pi": .188}
const SEAT_EYES = Vector3(0, .50, 0)
# From the back of the neck up to the middle of the head.
const NECK := Vector3(0, .19, .08)
const FOCUS_EYES := .62
const FOCUS_SMILE := .60
const NOD_DURATION := 0.42
const CIGAR_ORIGIN := Vector3(-0.045, 0.018, 0.008)
const CIGAR_ROT := Vector3(-0.14, 0.55, 0.0)
const CIGAR_MOUTHPIECE_Z := -0.057
var _species := &"bot"
var _mood := &"content"
var _reduced := false
var _voice := 0.0
var _width := 0.0
var _listening := false
var _nod := 0.0
var _prepare := 0.0
var _tilt := 0.0
var _lean := 0.0
var _work_blend := 0.0
var _eye_scale := 0.85
var _eye_look := Vector2.ZERO
var _pitch := 0.0
var _roll := 0.0
var _time := 0.0
var _elapsed := 0.0
var _typing := 0.0
var _blink := 0.0
var _aim := Vector2.ZERO
var _reading := Vector2(.36, 0) # Down at the keys when staged without a desk.
var _look := Vector2.ZERO
var _parts: Dictionary[String, MeshInstance3D] = {}
var _head: MeshInstance3D
var _habit: StringName = &""
var _habit_time := 0.0
var _habit_duration := 0.0
var _habit_side := 1
var _mug: Node3D
var _handle: Node3D
## A couch's laptop, whose moving lid the paws keep clear of.
var _laptop: Node3D
## Feet built apart, to stay planted while the body turns on a couch.
var _split := false
var _coaster := Transform3D.IDENTITY
var _cigar: Node3D
var _ember: StandardMaterial3D
var _tip: MeshInstance3D
var _smoke: Vapour

const Gait = preload("res://characters/gait.gd")
var gait: Gait:
	set(value):
		gait = value
		if gait:
			_clear_habit()
		_walking_body()
		if not gait:
			_refresh()


# Only travelling pets, and pets turning on a couch with planted feet, pay for
# independent feet. The seated mesh stays batched, including as a miniature.
func _walking_body() -> void:
	var apart := gait != null or _split
	var meshes := Sculpt.new().build(_species, apart)
	_parts.Body.mesh = meshes.Body
	for side: int in [-1, 1]:
		var key := "Foot" + str(side)
		if apart:
			if not _parts.has(key):
				_attach(key, meshes[key], self)
			if not gait:
				_parts[key].transform = Transform3D.IDENTITY
		elif _parts.has(key):
			_parts[key].free()
			_parts.erase(key)


func _step(side: int) -> void:
	var foot: MeshInstance3D = _parts["Foot" + str(side)]
	var pivot := Vector3(0.1 * side, 0, 0.158)
	if _species == &"crab":
		pivot.z = 0.028
	var sole := Vector3(pivot.x, 0, 0.035)
	var step := gait.foot(side, sole).translated_local(-pivot)
	foot.transform = Transform3D.IDENTITY.interpolate_with(step, gait.standing)


func set_species(value: StringName) -> void:
	if value in Sculpt.COLORS and value != _species:
		_clear_habit()
		_species = value
		if is_node_ready():
			_build()
		species_changed.emit(_species)

func set_mood(value: StringName) -> void:
	if value not in [&"stab", &"angry", &"happy", &"content"]:
		value = &"content"
	if value != _mood:
		_elapsed = 0
		_mood = value
		_typing = 0
		if _mood == &"happy":
			_prepare = 0.0
	if _mood == &"stab" or _mood == &"angry":
		_prepare = 0.0
	if _mood == &"angry" or is_celebrating():
		_clear_habit()
	_refresh()

func set_typing(intensity: float) -> void:
	_typing = clampf(intensity, 0, 1) if not _reduced else 0.0

func set_attention(target_local: Vector3) -> void:
	var direction := target_local - SEAT_EYES
	_aim.x = clampf(atan2(-direction.y, direction.length()), -.20, .19)
	_aim.y = clampf(atan2(direction.x, maxf(direction.z, .01)), -.42, .42)
	if _mood != &"stab" or _listening or _nod > 0.0:
		_refresh()


func set_listening(on: bool) -> void:
	if _listening == on:
		return
	_listening = on
	if on:
		_nod = 0.0
		_prepare = 0.0
		_clear_habit()
	_refresh()


func is_listening() -> bool:
	return _listening


func set_preparing(seconds: float) -> void:
	var next := 0.0 if (_reduced or _mood in [&"stab", &"angry"] or _listening or is_speaking()) else maxf(0.0, seconds)
	if is_equal_approx(_prepare, next):
		return
	_prepare = next
	if _prepare > 0.0:
		_clear_habit()
	_refresh()


func is_preparing() -> bool:
	return _prepare > 0.0


func acknowledge_send() -> void:
	if _reduced:
		return
	_nod = NOD_DURATION
	_clear_habit()
	_refresh()

# Heads are modelled around their middle. Tip them down from the neck instead, or a
# square chin swings back into the chest.
static func neck_shift(pitch: float, yaw: float) -> Vector3:
	var tipped := Basis(Vector3.RIGHT, maxf(pitch, 0)) * NECK
	return Basis(Vector3.UP, yaw) * (tipped - NECK)

static func jaw_offset(species: StringName) -> Vector3:
	# Keep Pi's mouth above the steep lower curve of the visor at both scales.
	var depth: float = JAW_DEPTH.get(species, .188)
	return Vector3(0, -.054 if species == &"pi" else -.072, depth)

func mouth_position() -> Vector3:
	var jaw: MeshInstance3D = _parts.Jaw
	return jaw.global_position


# Signed width: negative for rounded vowels, positive for spread lips.
func set_speaking(amount: float, width := 0.0) -> void:
	_voice = clampf(amount, 0, 1)
	_width = clampf(width, -1, 1) if _voice > 0 else 0.0
	if is_speaking():
		_prepare = 0.0
		_clear_habit()
	if _head:
		_articulate()

static func pose_jaw(jaw: Node3D, species: StringName, opening: float, width: float) -> void:
	if species == &"penguin":
		jaw.rotation.x = opening * (.62 - .12 * width)
		jaw.scale.x = 1 + .09 * width
	else:
		# The meter closes to dots. Lips close to the thickness of the smile.
		var closed := .08 if species == &"bot" else .18
		var height := closed + opening * (1.1 - closed - .28 * width)
		jaw.scale = Vector3(1.1 - .12 * opening + .4 * width, height, 1)

# The smile is the resting mouth. Speech swaps it for a jaw curled to match, which
# uncurls as it opens. Some expressions already hold the jaw open.
static func blend_smile(jaw: MeshInstance3D, smile: Node3D, opening: float, rest_jaw := Vector3.ZERO) -> void:
	var blend := smoothstep(0, .25, opening)
	var asking := rest_jaw != Vector3.ZERO
	var lips := jaw.get_blend_shape_count() > 0
	jaw.visible = opening > 0 or asking
	if lips:
		smile.visible = not jaw.visible
	else:
		smile.scale.x = 1 - .95 * blend
		smile.visible = blend < 1 and not asking
	if asking:
		jaw.scale = rest_jaw.lerp(jaw.scale, blend)
	if lips:
		var curl := 0.0 if asking else 1.0 - smoothstep(0, .4, opening)
		jaw.scale.x *= 1 + .25 * curl
		jaw.set_blend_shape_value(0, curl / jaw.scale.y)

func _articulate() -> void:
	# Leave enough pitch for the reading scan to stay on the monitor.
	var limit := .012 if _mood == &"stab" else .028
	var nod := 0.0 if _reduced else limit * smoothstep(.42, .92, _voice)
	_head.rotation.x = _pitch + nod
	var jaw: MeshInstance3D = _parts.Jaw
	pose_jaw(jaw, _species, _voice, _width)
	if _species != &"penguin":
		var rest := Vector3(.7, .4, 1) if _mood == &"angry" else Vector3.ZERO
		blend_smile(jaw, _parts.Smile, _voice, rest)

func is_speaking() -> bool:
	return _voice > 0.035

func is_celebrating() -> bool:
	return _mood == &"happy" and (_reduced or _elapsed < 1.35)

func set_habit(habit: StringName, elapsed: float, duration: float, look_side := 1) -> void:
	if gait or reply.engaged or _reduced or _voice > 0.035 or _mood == &"angry" or is_celebrating() or _listening or _nod > 0.0 or _prepare > 0.0 or habit == &"":
		_clear_habit()
		return
	if _habit != habit:
		if _habit == &"coffee":
			_restore_mug()
		if _smoke:
			_clear_cigar()
	_habit = habit
	_habit_time = maxf(0.0, elapsed)
	_habit_duration = maxf(0.01, duration)
	_habit_side = -1 if look_side < 0 else 1
	if _habit == &"cigar":
		_ensure_cigar()

func set_reduced_motion(enabled: bool) -> void:
	_reduced = enabled
	if enabled:
		reply.reset(self)
		_typing = 0
		_prepare = 0.0
		_clear_habit()
	set_process(not enabled)
	_refresh()

func _ready() -> void:
	# The monitor sits off-centre. Cache its near, lower corner in seat space.
	var screen := get_node_or_null("../../monitor_surface") as Node3D
	if screen:
		var line := to_local(screen.to_global(Vector3(.18, -.115, 0))) - SEAT_EYES
		_reading = Vector2(atan2(-line.y, line.length()), atan2(line.x, line.z))
		# Tipping lowers the head, so aim again from where it ends up.
		line -= neck_shift(_reading.x, _reading.y)
		_reading = Vector2(atan2(-line.y, line.length()), atan2(line.x, line.z))
	_laptop = get_node_or_null("../../Laptop") as Node3D
	_bind_mug()
	_time = randf_range(0, 10)
	_blink = randf_range(1, 5)
	set_process(not _reduced)
	_build()

func _exit_tree() -> void:
	_clear_habit()

func _bind_mug() -> void:
	_mug = get_node_or_null("../../mug") as Node3D
	if not _mug:
		return
	_handle = _mug.get_node_or_null("handle") as Node3D
	if not _mug.has_meta(&"coaster"):
		_mug.set_meta(&"coaster", _mug.transform)
	_coaster = _mug.get_meta(&"coaster")
	for node in _mug.find_children("*", "MeshInstance3D", true, false):
		(node as MeshInstance3D).layers = 2

func _restore_mug() -> void:
	if is_instance_valid(_mug) and _mug.has_meta(&"coaster"):
		var home: Transform3D = _mug.get_meta(&"coaster")
		if not _mug.transform.is_equal_approx(home):
			_mug.transform = home

func finish_habit() -> void:
	_clear_habit(true)

func _clear_habit(completed := false) -> void:
	if _habit == &"coffee":
		_restore_mug()
	if _smoke:
		_clear_cigar(completed)
	_habit = &""
	_habit_time = 0.0
	_habit_duration = 0.0

func _clear_cigar(linger := false) -> void:
	if _cigar:
		_cigar.free()
		_cigar = null
		_ember = null
		_tip = null
	if _smoke and not linger:
		_smoke.free()
		_smoke = null

func _cigar_part(parent: Node3D, label: String, mesh: PrimitiveMesh, mat: StandardMaterial3D, pos: Vector3, rot_x := PI * 0.5) -> MeshInstance3D:
	mesh.material = mat
	var part := MeshInstance3D.new()
	part.name = label
	part.mesh = mesh
	part.position = pos
	part.rotation.x = rot_x
	part.layers = 2
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(part)
	return part

func _ensure_cigar() -> void:
	if is_instance_valid(_cigar) or not _parts.has("Hand1"):
		return
	var prop := Node3D.new()
	prop.name = "Cigar"
	prop.position = CIGAR_ORIGIN
	prop.rotation = CIGAR_ROT
	var body_mesh := CylinderMesh.new()
	body_mesh.top_radius = 0.0128
	body_mesh.bottom_radius = 0.0138
	body_mesh.height = 0.118
	body_mesh.radial_segments = 14
	var wrap_mat := StandardMaterial3D.new()
	wrap_mat.albedo_color = Color("522d16")
	wrap_mat.roughness = 0.72
	_cigar_part(prop, "Wrapper", body_mesh, wrap_mat, Vector3(0.0, 0.0, 0.002))
	var band_mesh := CylinderMesh.new()
	band_mesh.top_radius = 0.0146
	band_mesh.bottom_radius = 0.0146
	band_mesh.height = 0.018
	band_mesh.radial_segments = 14
	var band_mat := StandardMaterial3D.new()
	band_mat.albedo_color = Color("e8b248")
	band_mat.metallic = 0.75
	band_mat.roughness = 0.24
	_cigar_part(prop, "Band", band_mesh, band_mat, Vector3(0.0, 0.0, -0.018))
	var ash_mesh := CylinderMesh.new()
	ash_mesh.top_radius = 0.0122
	ash_mesh.bottom_radius = 0.0128
	ash_mesh.height = 0.018
	ash_mesh.radial_segments = 12
	var ash_mat := StandardMaterial3D.new()
	ash_mat.albedo_color = Color("969188")
	ash_mat.roughness = 0.94
	_cigar_part(prop, "Ash", ash_mesh, ash_mat, Vector3(0.0, 0.0, 0.063))
	var tip_mesh := SphereMesh.new()
	tip_mesh.radius = 0.0124
	tip_mesh.height = 0.016
	tip_mesh.radial_segments = 12
	tip_mesh.rings = 6
	_ember = StandardMaterial3D.new()
	_ember.albedo_color = Color("ff7828")
	_ember.emission_enabled = true
	_ember.emission = Color("ff4a0e")
	_ember.emission_energy_multiplier = 2.2
	_tip = _cigar_part(prop, "Ember", tip_mesh, _ember, Vector3(0.0, 0.0, 0.072), 0.0)
	# The actor owns the trail so stowing the prop doesn't shrink or hide it.
	_smoke = Vapour.new(true)
	_smoke.name = "CigarSmoke"
	add_child(_smoke)
	_parts["Hand1"].add_child(prop)
	_cigar = prop

func _build() -> void:
	_clear_cigar()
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
	if gait or _split:
		_walking_body()
	if _habit == &"cigar" and not _reduced:
		_ensure_cigar()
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
	reply.advance(self, _species, delta)
	if reply.engaged:
		set_attention(reply.focus)
	if reply.seated != _split:
		_split = reply.seated
		_walking_body()
	_elapsed += delta
	if _nod > 0.0:
		_nod = maxf(0.0, _nod - delta)
	if _prepare > 0.0:
		_prepare = maxf(0.0, _prepare - delta)
	if _smoke and not _cigar and not _smoke.advance(delta, 0.0):
		_clear_cigar()
	if not is_visible_in_tree():
		return
	_time += delta
	_blink -= delta
	if _blink < -.18:
		_blink = randf_range(2.4, 6.2)
	_pose(delta)

func _pose(delta: float) -> void:
	var t := 0.0 if _reduced else _time
	var working := _mood == &"stab" and not _listening and not reply.engaged
	var asking := _mood == &"angry"
	var nodding := _nod > 0.0 and not _reduced
	var preparing := _prepare > 0.0 and not _reduced and not _listening and not asking and not working and _voice <= 0.035
	var engaged := working or (preparing and not nodding)
	var habit := &"" if reply.engaged or _reduced or asking or is_celebrating() or _voice > 0.035 or _listening or nodding or preparing else _habit
	var ht := _habit_time
	var hdur := _habit_duration
	var stretch := 0.0
	var coffee_grip := 0.0
	var coffee_lift := 0.0
	var cigar_show := 0.0
	var cigar_puff := 0.0
	var glance_amt := 0.0
	match habit:
		&"glance":
			glance_amt = smoothstep(0.0, 0.55, ht) * (1.0 - smoothstep(hdur - 0.6, hdur, ht))
		&"stretch":
			stretch = smoothstep(0.0, 0.75, ht) * (1.0 - smoothstep(hdur - 0.85, hdur, ht))
		&"coffee":
			coffee_grip = smoothstep(0.0, 0.65, ht) * (1.0 - smoothstep(hdur - 0.7, hdur, ht))
			coffee_lift = smoothstep(0.65, 1.45, ht) * (1.0 - smoothstep(2.75, 3.5, ht))
		&"cigar":
			cigar_show = smoothstep(0.0, 1.4, ht) * (1.0 - smoothstep(hdur - 1.6, hdur, ht))
			# Fit whole draws to the break, leaving the last few seconds for resting and stowing.
			var draws := maxf(1.0, roundf(hdur / 13.5))
			var period := clampf(hdur / draws, 12.5, 14.5)
			var phase := fposmod(ht, period)
			if ht - phase + 5.8 <= hdur - 3.5:
				cigar_puff = smoothstep(1.4, 2.4, phase) * (1.0 - smoothstep(4.6, 5.8, phase))
	_update_props(coffee_lift, cigar_show, cigar_puff)
	var joy := 0.0
	if _mood == &"happy" and not _listening and not nodding and not preparing:
		joy = 1.0 if _reduced else smoothstep(0,.19,_elapsed) * (1 - smoothstep(.8,1.34,_elapsed))
	var pleased := maxf(joy, maxf(stretch * 0.85, coffee_lift * 0.75))
	var bob := sin(t*2.3) * .004 + joy * (.018 + .012*sin(12*_elapsed)) + stretch * 0.024
	var glance := _aim
	if reply.engaged or _listening or nodding:
		glance = Vector2(_aim.x, reply.yaw - reply.twist) if reply.seated else _aim
	elif engaged and habit == &"":
		glance = _reading
		if not _reduced:
			glance.y += .048 * sin(2.7*t)
			glance.x += .045 * smoothstep(.5, .96, sin(1.8*t))
	elif habit == &"glance":
		glance = Vector2(-0.05 * glance_amt, clampf(_aim.y + 0.34 * _habit_side * glance_amt, -0.52, 0.52))
	elif habit == &"stretch":
		glance = Vector2(-0.22 * stretch, _aim.y * (1.0 - 0.6 * stretch))
	elif habit == &"coffee":
		glance = Vector2(-0.11 * coffee_lift + 0.14 * coffee_grip * (1.0 - coffee_lift), 0.12 * coffee_grip * (1.0 - coffee_lift))
	elif habit == &"cigar":
		var exhale := cigar_show * (1.0 - cigar_puff)
		glance = Vector2(-0.13 * exhale - 0.04 * cigar_puff, 0.16 * _habit_side * exhale)
	elif not asking and not _reduced:
		glance.y += .13 * smoothstep(.8,.99,sin(t*1.2))
	if gait:
		glance = Vector2(-0.05 * gait.spring, 0.06 * gait.swing)
		engaged = false
	# The eyes pick up the next line before the head follows.
	var work_target := 1.0 if engaged and habit == &"" else 0.0
	var smooth := delta > 0.0 and not _reduced
	_work_blend = lerpf(_work_blend, work_target, 1.0 - exp(-delta * 10.0)) if smooth else work_target
	_look = _look.lerp(glance, 1.0 - exp(-delta * 8.0)) if smooth else glance
	_eye_look = _eye_look.lerp(glance, 1.0 - exp(-delta * 20.0)) if smooth else glance
	var nod_pitch := 0.22 * sin(PI * (1.0 - _nod / NOD_DURATION)) if nodding else 0.0
	var lean_target := 0.015 if _listening and not _reduced else 0.0
	_lean = lerpf(_lean, lean_target, 1.0 - exp(-delta * 10.0)) if smooth else lean_target
	var tilt_target := 0.08 if _listening and not _reduced else 0.0
	_tilt = lerpf(_tilt, tilt_target, 1.0 - exp(-delta * 10.0)) if smooth else tilt_target
	var roll_target := reply.tilt if reply.engaged else -.11 if asking else _tilt + .09 * _habit_side * glance_amt + .046 * sin(t*1.5)
	_roll = lerpf(_roll, roll_target, 1.0 - exp(-delta * 10.0)) if smooth else roll_target
	_pitch = _look.x - joy*.08 + nod_pitch
	var turn := reply.twist
	_head.position = SEAT_EYES + Vector3(0.0, bob + reply.lift, _lean) + neck_shift(_pitch, _look.y + turn)
	_head.rotation = Vector3(_pitch, _look.y + turn, _roll)
	# Swivel the crab's base too, so the two halves still read as one block.
	_parts.Body.rotation.y = _look.y if _species == &"crab" and not reply.seated else turn
	_expression(Vector2(_eye_look.x, clampf(_eye_look.y, -.52, .52)), pleased, asking, cigar_show, delta)
	for side: int in [-1,1]:
		if _species == &"herald":
			var wing: MeshInstance3D = _parts["Wing"+str(side)]
			wing.position = Basis(Vector3.UP, turn) * Vector3(side*.209,.086,0)
			wing.rotation.y = turn
			wing.rotation.z = side * (.018*sin(3*t) - (joy + stretch * 0.5)*.23*sin(16*t))
			if gait:
				wing.rotation.z += side * 0.32 * gait.spring
		if gait:
			_step(side)
		_arm(side, engaged, working, asking, joy, t, delta, stretch, coffee_grip, cigar_show, cigar_puff)
	if _cigar:
		_smoke.global_position = _tip.global_position
		var strength := smoothstep(0.25, 0.85, cigar_show) * lerpf(0.8, 2.0, cigar_puff)
		_smoke.advance(delta, strength)

func _update_props(coffee_lift: float, cigar_show: float, cigar_puff: float) -> void:
	if is_instance_valid(_mug) and _mug.has_meta(&"coaster"):
		var home: Transform3D = _mug.get_meta(&"coaster")
		var target := home
		if coffee_lift > 0.0 and get_parent() is Node3D:
			var drink := Transform3D(Basis(Vector3.UP, -1.85) * Basis(Vector3.RIGHT, 0.22), Vector3(0.055, 0.345, 0.305))
			target = home.interpolate_with((get_parent() as Node3D).transform * drink, coffee_lift)
		if not _mug.transform.is_equal_approx(target):
			_mug.transform = target
	if is_instance_valid(_cigar):
		_cigar.visible = cigar_show > 0.02
		_cigar.scale = Vector3.ONE * clampf(cigar_show * 1.4, 0.01, 1.0)
		if _ember:
			_ember.emission_energy_multiplier = lerpf(2.2, 6.8, cigar_puff)

func _expression(glance: Vector2, joy: float, asking: bool, cigar_show := 0.0, delta := 0.0) -> void:
	var blink := 0.0 if _reduced else 1.0 - smoothstep(0,.09,absf(_blink+.09))
	var eyes: MeshInstance3D = _parts.Eyes
	eyes.visible = _listening or (_nod > 0.0 and not _reduced) or (_prepare > 0.0 and not _reduced) or joy < .55
	_parts.Joy.visible = not eyes.visible
	eyes.position = Vector3(glance.y*.026,-glance.x*.035,EYE_DEPTH[_species])
	_parts.Joy.position = eyes.position
	var calm := lerpf(1.0, 0.62, cigar_show)
	var eye_target := 1.0 if asking else lerpf(.85, FOCUS_EYES, _work_blend)
	_eye_scale = lerpf(_eye_scale, eye_target, 1.0 - exp(-delta * 12.0)) if delta > 0.0 and not _reduced else eye_target
	eyes.scale.y = (1 - .94*blink) * _eye_scale * calm
	var jaw: MeshInstance3D = _parts.Jaw
	jaw.position = jaw_offset(_species)
	if _species != &"penguin":
		var smile: MeshInstance3D = _parts.Smile
		smile.position = jaw.position
		smile.scale.y = lerpf(.9 + joy*.65, FOCUS_SMILE, _work_blend)
	_articulate()

func _arm(side: int, engaged: bool, working: bool, asking: bool, joy: float, t: float, delta: float,
		stretch := 0.0, coffee_grip := 0.0, cigar_show := 0.0, cigar_puff := 0.0) -> void:
	var suffix := str(side)
	var hand: MeshInstance3D = _parts["Hand" + suffix]
	# Claude rests its stubs at its sides, where they break the square outline.
	var point := Vector3(.234*side,.265,.03) if _species == &"crab" else Vector3(.185*side,.166,.163)
	var lift := joy
	var angle := Vector3.ZERO
	var habit_arm := false
	if engaged and coffee_grip <= 0.0:
		var tap := 0.0 if _reduced or not working else .031*_work_blend*smoothstep(0,.2,_typing)*maxf(0,sin(19*t)*side)
		# A still pet is posed once, so it takes the pose for an open lid.
		var back: float = 0.0 if _reduced or not _laptop else _laptop.call(&"paw_guard")
		point = Vector3(.112*side,.165+tap,.30 - back)
	elif asking and side == 1:
		lift = 1.0
		if not _reduced:
			lift = smoothstep(0,.28,_elapsed) * (1 - .28*smoothstep(1.1,1.57,_elapsed))
	if stretch > 0.0:
		habit_arm = true
		var reach := Vector3(0.285 * side, 0.475, 0.145)
		point = point.lerp(reach, stretch)
		angle = Vector3(-0.68 * stretch, 0.0, side * 0.34 * stretch)
	elif coffee_grip > 0.0 and side == 1:
		habit_arm = true
		var mug_target := Vector3(0.08, 0.35, 0.28)
		if is_instance_valid(_handle):
			mug_target = to_local(_handle.global_position) + Vector3(0.02, -0.005, -0.025)
		point = point.lerp(mug_target, coffee_grip)
		angle = Vector3(-0.35 * coffee_grip, 0.0, 0.22 * coffee_grip)
	elif cigar_show > 0.0 and side == 1:
		habit_arm = true
		var casual := Vector3(0.255 + 0.006 * sin(t * 0.72), 0.285 + 0.008 * sin(t * 1.1), 0.275)
		var inhale_angle := Vector3(-0.22, -0.18, -0.10)
		var tip_in_hand := CIGAR_ORIGIN + Basis.from_euler(CIGAR_ROT) * Vector3(0.0, 0.0, CIGAR_MOUTHPIECE_Z)
		var mouth_pad := Vector3(0.0, 0.016, 0.055) if _species == &"penguin" else Vector3(0.012, 0.0, 0.016)
		var mouth_local := _head.position + _head.basis * (jaw_offset(_species) + mouth_pad)
		var inhale := mouth_local - Basis.from_euler(inhale_angle) * tip_in_hand
		var arc := Vector3(0.0, 0.0, 0.055 * sin(cigar_puff * PI))
		point = point.lerp(casual.lerp(inhale, cigar_puff) + arc, cigar_show)
		angle = Vector3(inhale_angle.x * cigar_puff * cigar_show, inhale_angle.y * cigar_show, inhale_angle.z * cigar_show)
	if not habit_arm:
		var wave := 0.0 if _reduced else sin(_elapsed*14) * (1-smoothstep(.68,1.10,_elapsed))
		point = point.lerp(Vector3((.266+.027*wave)*side,.436+.03*wave,.219),lift)
		var pitch := .22 if _species == &"crab" else -.81
		angle = Vector3(pitch*lift,0,side*lift*(.27+wave*.45))
	var rate := lerpf(12.0, 30.0, _work_blend) if engaged and not habit_arm else 12.0
	var shoulder := Basis(Vector3.UP, reply.twist) * Vector3(.149*side,.25,.02)
	# Hands off the keys, the lap hands follow the chest halfway.
	point = Basis(Vector3.UP, reply.twist * .5) * point
	var weight := 1.0 if delta == 0 else 1 - exp(-delta*rate)
	if gait:
		var spread := 0.24 if _species == &"crab" else 0.215
		if _species == &"penguin":
			spread += 0.058
		var swing := -side * gait.swing
		var reach := Vector3(side * (spread + 0.11 * gait.tuck), 0.105 + 0.06 * absf(swing) + 0.15 * gait.tuck, 0.055 + 0.15 * swing)
		point = point.lerp(reach, gait.standing)
		angle = angle.lerp(Vector3(0.56 - swing * 0.36, 0, side * 0.2), gait.standing)
		if gait.grab > 0.0:
			var edge := gait.body.affine_inverse() * (gait.ledge + Vector3(0.12 * side, 0, 0))
			point = point.lerp(shoulder + (edge - shoulder).limit_length(0.22), gait.grab)
			angle = angle.lerp(Vector3.ZERO, gait.grab)
		weight = 1.0
	# Leave settled joints alone at idle and between keyboard bursts.
	if hand.position.is_equal_approx(point) and hand.rotation.is_equal_approx(angle):
		return
	hand.position = hand.position.lerp(point, weight)
	hand.rotation = hand.rotation.lerp(angle,weight)
	var elbow := shoulder.lerp(hand.position,.5)
	if _species != &"crab":
		elbow += Vector3(.043*side,-.057,-.013)
	_link(_parts["Sleeve"+suffix], shoulder, elbow)
	_link(_parts["Cuff"+suffix], elbow, hand.position)

func _link(part: MeshInstance3D, a: Vector3, b: Vector3) -> void:
	var axis := b - a
	var basis := Basis(Quaternion(Vector3.BACK, axis.normalized()))
	basis.z *= (axis.length()+.045) / .15
	part.transform = Transform3D(basis,(a+b)*.5)
