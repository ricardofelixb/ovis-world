extends Node3D

## One pull request on a room's board. The lamp says how it stands. Green is
## clearly the brightest and red the darkest, so they differ without hue too.

const Idle = preload("res://worlds/shared/idle_screen.gd")
const Board = preload("operations_board.gd")
const SIZE := Vector3(0.93, 0.198, 0.012)
const MOVE_SECONDS := 0.4
const LEAVE_SECONDS := 0.5
const STAMP_SECONDS := 0.2
const TITLE_WIDTH := 0.785
const TITLE_HEIGHT := 0.043
const TITLE_SPACING := 0.86
# The words are for close up. Lamps carry the room.
const READING_DISTANCE := 7.0
const FADE_DISTANCE := 2.0
const LAMPS := {"ready":Color("2fd47c"), "blocked":Color("ff3d2e"), "waiting":Color("f29a1f")}
const GLOWS := {"ready":1.0, "blocked":0.7, "waiting":0.8}
const UNLIT := Color("26302f")
const BADGES := {
	"review_requested": ["YOUR REVIEW", Board.GOLD],
	"ready": ["READY", Board.MINT],
	"checks_failed": ["CHECKS FAILED", Color("ff8f85")],
	"changes_requested": ["CHANGES", Color("ff8f85")],
	"conflicts": ["CONFLICTS", Color("ff8f85")],
	"checks": ["CHECKS", Color("f6c270")],
	"review": ["NEEDS REVIEW", Color("f6c270")],
	"draft": ["DRAFT", Color("c8c0ad")],
	"blocked": ["BLOCKED", Color("ff8f85")],
}

static var _shared := {}

## The card as the companion last sent it.
var data := {}
var dimmed := false
var slot := -1
var _plate: MeshInstance3D
var _bezel := MeshInstance3D.new()
var _lens := MeshInstance3D.new()
var _number: Label3D
var _badge: Label3D
var _title: Label3D
var _stamp: Node3D
var _stamp_at := Vector2(0.3, 0.061)
var _stamp_scale := 1.0
var _edge: MeshInstance3D
var _tween: Tween


func _init() -> void:
	_plate = _add(MeshInstance3D.new(), _mesh("plate"))
	_mount(_add(_bezel, _mesh("bezel")), 0.007)
	_mount(_add(_lens, null), 0.011)
	_number = _text(0.044, Vector3(-0.345, 0.062, 0.0075), Board.GOLD)
	_badge = _text(0.032, Vector3(0.440, 0.062, 0.0075), Board.GOLD)
	_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_title = _text(TITLE_HEIGHT, Vector3(-0.345, 0.036, 0.0075), Board.PAPER)
	_title.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_title.line_spacing = -_title.font_size * (1.0 - TITLE_SPACING)


func _add(item: MeshInstance3D, mesh: Mesh) -> MeshInstance3D:
	item.mesh = mesh
	item.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(item)
	return item


# Turned parts lie along Y. Face them out of the card.
func _mount(part: MeshInstance3D, out: float) -> void:
	part.position = Vector3(-0.406, 0, out)
	part.rotation.x = PI / 2


static func board_text(height: float) -> Label3D:
	var label := Label3D.new()
	label.font_size = 64
	label.pixel_size = height / label.font_size
	label.outline_size = 0
	label.visibility_range_end = READING_DISTANCE
	label.visibility_range_end_margin = FADE_DISTANCE
	label.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	return label


func _text(height: float, at: Vector3, ink: Color) -> Label3D:
	var label := board_text(height)
	label.modulate = ink
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.position = at
	add_child(label)
	return label


## Every card shares these, so a full board batches into a few draws.
static func _mesh(part: String) -> Mesh:
	if _shared.has(part):
		return _shared[part]
	var mesh: PrimitiveMesh
	var finish := StandardMaterial3D.new()
	match part:
		"plate":
			mesh = _box(SIZE)
			finish.albedo_color = Color("2f474c")
			finish.roughness = 0.62
			finish.metallic_specular = 0.2
		"edge":
			mesh = _box(SIZE + Vector3(0.01, 0.01, -0.004))
			finish.albedo_color = Board.GOLD
			finish.emission_enabled = true
			finish.emission = Board.GOLD
			finish.emission_energy_multiplier = 0.5
		"bezel", "review":
			mesh = _disc(0.031, 0.006)
			finish.albedo_color = Board.GOLD if part == "review" else Color("0b1112")
			finish.roughness = 0.4
		"stamp":
			mesh = _box(Vector3(0.262, 0.066, 0.006))
			# Less mirror than the trim, or it goes dark away from a lamp.
			finish = preload("res://decor/finishes/brass.tres").duplicate()
			finish.metallic = 0.35
		_:
			var state := part.get_slice("|", 0)
			mesh = _disc(0.023, 0.008)
			var tint: Color = LAMPS.get(state, UNLIT)
			finish.albedo_color = tint.darkened(0.6) if LAMPS.has(state) else UNLIT
			finish.roughness = 0.35
			finish.emission_enabled = LAMPS.has(state)
			finish.emission = tint
			finish.emission_energy_multiplier = GLOWS.get(state, 0.0) * (0.35 if part.ends_with("|dim") else 1.0)
	mesh.material = finish
	_shared[part] = mesh
	return mesh


## Every look a card can take, to draw once before the player can see a board.
## Drawing a look for the first time can stall the game while its shader compiles.
static func looks() -> Node3D:
	var all := Node3D.new()
	for state: String in ["ready", "draft", "merged"]:
		var card := new()
		all.add_child(card)
		card.position.y = all.get_child_count() * SIZE.y
		card.show_card({"number":0, "title":state, "state":state, "review_requested":state == "ready"}, false, true)
		card.aim(true)
	return all


static func _box(size: Vector3) -> BoxMesh:
	var box := BoxMesh.new()
	box.size = size
	return box


static func _disc(radius: float, depth: float) -> CylinderMesh:
	var disc := CylinderMesh.new()
	disc.bottom_radius = radius
	disc.top_radius = radius * 0.86
	disc.height = depth
	disc.radial_segments = 32
	disc.rings = 0
	return disc


func show_card(next: Dictionary, dim: bool, still: bool) -> void:
	dim = dim or next.get("stale", false)
	var merged: bool = next.state == "merged"
	var stamped: bool = merged and data.get("state", "merged") != "merged"
	if next.get("title") != data.get("title") or next.get("number") != data.get("number"):
		_number.text = "#%d" % next.number
		var title: String = next.title
		_title.text = "\n".join(Idle._wrap_lines(ThemeDB.fallback_font, title, TITLE_WIDTH / _title.pixel_size, _title.font_size, 2))
	data = next
	dimmed = dim
	_lens.mesh = _mesh("%s|%s" % [next.state, "dim" if dim else "lit"])
	_number.modulate = Board.GOLD.darkened(0.45) if dim else Board.GOLD
	_title.modulate = Board.PAPER.darkened(0.45) if dim else Board.PAPER
	_show_badge(next, merged, dim)
	if merged and not _stamp:
		_press(stamped and not still)
	elif not merged and _stamp:
		_stamp.free()
		_stamp = null


func _show_badge(next: Dictionary, merged: bool, dim: bool) -> void:
	var requested: bool = not merged and next.get("review_requested", false)
	_bezel.mesh = _mesh("review" if requested and not dim else "bezel")
	_badge.pixel_size = (0.042 if requested else 0.032) / _badge.font_size
	if merged:
		_badge.text = ""
		return
	var badge_key: String = "review_requested" if requested else str(next.get("reason", next.state))
	if not BADGES.has(badge_key):
		badge_key = str(next.state)
	var spec: Array = BADGES.get(badge_key, [])
	if spec.is_empty():
		_badge.text = ""
		return
	_badge.text = spec[0]
	var ink: Color = spec[1]
	_badge.modulate = ink.darkened(0.45) if dim else ink


func _press(animate: bool) -> void:
	_stamp = Node3D.new()
	add_child(_stamp)
	_stamp.position = Vector3(_stamp_at.x, _stamp_at.y, 0.011)
	_stamp.rotation.z = deg_to_rad(2)
	_stamp.scale = Vector3.ONE * _stamp_scale
	var plate := _add(MeshInstance3D.new(), _mesh("stamp"))
	plate.reparent(_stamp, false)
	var word := _text(0.052, Vector3(0, 0, 0.0036), Color("2b1c0c"))
	word.text = "MERGED"
	word.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	word.reparent(_stamp, false)
	if animate:
		var tween := _stamp.create_tween().set_parallel().set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
		tween.tween_property(_stamp, "position:z", _stamp.position.z, STAMP_SECONDS)
		tween.tween_property(_stamp, "scale", _stamp.scale, STAMP_SECONDS)
		_stamp.position.z = 0.14
		_stamp.scale *= 1.5


## A brass edge while the player's gaze rests on it.
func aim(on: bool) -> void:
	if not _edge:
		_edge = _add(MeshInstance3D.new(), _mesh("edge"))
	_edge.visible = on


## Leaves only the lamp and the stamp, for the back of a picked-up card.
func strip(stamp_at: Vector2, stamp_scale: float) -> void:
	_stamp_at = stamp_at
	_stamp_scale = stamp_scale
	for part: Node3D in [_plate, _number, _badge, _title]:
		part.hide()


## Lifts clear of the other cards on the way, so two can swap without touching.
func move_to(at: Vector3, still: bool) -> void:
	if _tween:
		_tween.kill()
	if still:
		position = at
		return
	_tween = create_tween().set_trans(Tween.TRANS_SINE)
	_tween.tween_property(self, "position", at, MOVE_SECONDS)
	_tween.parallel().tween_method(func(t: float) -> void: position.z = at.z + sin(t * PI) * (0.03 + 0.004 * (get_index() % 8)), 0.0, 1.0, MOVE_SECONDS)


func leave(still: bool) -> void:
	if _tween:
		_tween.kill()
	if still:
		queue_free()
		return
	_tween = create_tween().set_parallel().set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
	_tween.tween_property(self, "position", position + Vector3(0.34 * signf(position.x), 0, 0.03), LEAVE_SECONDS)
	for part: GeometryInstance3D in find_children("*", "GeometryInstance3D", true, false):
		_tween.tween_property(part, "transparency", 1.0, LEAVE_SECONDS)
	_tween.chain().tween_callback(queue_free)
