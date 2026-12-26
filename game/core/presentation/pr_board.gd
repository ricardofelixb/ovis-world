extends Node3D

## A small sibling of the lobby directory that stands in one office room and
## shows its workspace's open pull requests. Origin on the floor, facing +Z.

const Card = preload("pr_card.gd")
const Board = preload("operations_board.gd")
const Joinery = preload("res://worlds/shared/joinery.gd")
const FELT = preload("res://decor/finishes/felt.tres")
const SIZE := Vector2(2.06, 1.34)
const CENTER := 1.11
const DEPTH := 0.05
const COLUMNS := 2
const PITCH := Vector2(0.962, 0.242)
const TOP := 0.354
const FOOT := -0.555
const BUTTON_X := 0.40
const NOTICES := {"gh_missing":"Install GitHub CLI on %s", "gh_signed_out":"Sign in to GitHub on %s"}
const GLOW := 0.42
const UNREADABLE := "Can't read pull requests right now"

var cards: Dictionary[String, Card] = {}
## Navigation skips holes. Card.slot gives the physical position on the felt.
var ordered: Array[Card] = []
var nearby := true
var page := 0
var pages := 1
var _face := Node3D.new()
var _more: Label3D
var _note: Label3D
var _frame := {}
var _eye: Camera3D
var _focused := false
var _pending_order := false
var _turn: Tween
var _outgoing: Array[Card] = []
var _lost := false
var _fade := 0.0
var _light := OmniLight3D.new()


func _init() -> void:
	_build()
	add_child(_face)
	_face.position = Vector3(0, CENTER, DEPTH / 2 + 0.004)
	_more = _text(0.045)
	_more.position = Vector3(0.945, FOOT, 0)
	_more.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_note = _text(0.052)
	# The ceiling lights graze the face. A short shadowless pool, like the
	# room's own, keeps the felt and cards readable at night.
	_light.position = Vector3(0, 1.5, 0.95)
	_light.light_color = Color("ffdaab")
	_light.light_energy = GLOW
	_light.light_specular = 0.036
	_light.light_volumetric_fog_energy = 0
	_light.light_bake_mode = Light3D.BAKE_DISABLED
	_light.omni_range = 2.1
	_light.omni_attenuation = 0.72
	_light.distance_fade_enabled = true
	_light.distance_fade_begin = 14.0
	_light.distance_fade_length = 5.0
	add_child(_light)


func _text(height: float) -> Label3D:
	var label := Card.board_text(height)
	label.modulate = Board.GOLD.darkened(0.25)
	_face.add_child(label)
	return label


func _build() -> void:
	var body := StaticBody3D.new()
	add_child(body)
	var shape := BoxShape3D.new()
	shape.size = Vector3(SIZE.x, CENTER + SIZE.y / 2, 0.36)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	collision.position.y = shape.size.y / 2
	body.add_child(collision)
	var joinery := Joinery.new()
	joinery._wall = body
	var wood := Joinery.WOOD
	var brass := Joinery.BRASS
	var half := SIZE / 2
	var rail := 0.034
	joinery._box(wood, Vector3(0, CENTER, -0.008), Vector3(SIZE.x - 0.01, SIZE.y - 0.01, DEPTH - 0.016))
	joinery._box(FELT, Vector3(0, CENTER, DEPTH / 2 - 0.004), Vector3(SIZE.x - rail * 2, SIZE.y - rail * 2, 0.008))
	for side: int in [-1, 1]:
		joinery._box(wood, Vector3(side * (half.x - rail / 2), CENTER, 0), Vector3(rail, SIZE.y, DEPTH + 0.016))
		joinery._box(wood, Vector3(0, CENTER + side * (half.y - rail / 2), 0), Vector3(SIZE.x - rail * 2, rail, DEPTH + 0.016))
		# A brass bead inside the frame, as on the directory.
		joinery._box(brass, Vector3(side * (half.x - rail - 0.003), CENTER, DEPTH / 2 + 0.004), Vector3(0.006, SIZE.y - rail * 2, 0.012))
		joinery._box(brass, Vector3(0, CENTER + side * (half.y - rail - 0.003), DEPTH / 2 + 0.004), Vector3(SIZE.x - rail * 2, 0.006, 0.012))
		var x := side * 0.82
		var foot := CENTER - half.y
		joinery._box(wood, Vector3(x, foot / 2 + 0.012, 0), Vector3(0.042, foot - 0.024, 0.036))
		joinery._box(brass, Vector3(x, foot - 0.012, 0), Vector3(0.046, 0.024, 0.04))
		joinery._box(wood, Vector3(x, 0.017, 0), Vector3(0.05, 0.026, 0.36))
		joinery._box(brass, Vector3(x, 0.002, 0), Vector3(0.054, 0.004, 0.364))
	joinery._commit()
	for part: MeshInstance3D in body.find_children("*", "MeshInstance3D", false, false):
		if part.material_override == wood:
			part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


static func slot(index: int) -> Vector3:
	return Vector3((index % COLUMNS - 0.5) * PITCH.x, TOP - floorf(index / float(COLUMNS)) * PITCH.y, Card.SIZE.z / 2)


## Where the cards hang, facing the reader.
func face() -> Transform3D:
	return _face.global_transform


func card_at(index: int) -> Card:
	return ordered[index] if index >= 0 and index < ordered.size() else null


## Takes the previous workspace down at once, cards on their way off included.
func clear() -> void:
	finish_turn()
	for card in _face.get_children():
		if card is Card:
			card.free()
	cards.clear()
	ordered.clear()
	page = 0
	pages = 1
	_frame = {}
	_pending_order = false
	_more.text = ""
	_note.text = ""


## Keep only the current page live. Reapply its latest ranking once the reader
## turns away, without replaying intermediate updates or animating the swap.
func update_view(eye: Camera3D, focused: bool) -> bool:
	_eye = eye
	_focused = focused
	if not _pending_order or _being_read():
		return false
	_pending_order = false
	finish_turn()
	var rows: Array = _frame.cards
	_place_cards(rows, true)
	return true


# Check visibility only on refresh or while a reorder is pending. At arm's
# length the reader may see just one column, with the centre off screen.
func _being_read() -> bool:
	if _focused:
		return true
	if not is_instance_valid(_eye) or not visible:
		return false
	var offset := _eye.global_position - _face.global_position
	var reach := Card.READING_DISTANCE + Card.FADE_DISTANCE
	if offset.length_squared() > reach * reach or offset.dot(_face.global_basis.z) <= 0:
		return false
	if _eye.is_position_in_frustum(_face.global_position):
		return true
	var size := Vector3(SIZE.x, SIZE.y, DEPTH)
	var bounds := face() * AABB(-size / 2, size)
	for plane in _eye.get_frustum():
		if plane.is_point_over(bounds.get_support(-plane.normal)):
			return false
	return true


# A shorter page may have holes. Only new cards may fill them while someone
# is reading, so a surviving card never moves out from under the pointer.
func _keep_slots(rows: Array) -> Array:
	var stable := []
	stable.resize(rows.size())
	var remaining := []
	for row: Dictionary in rows:
		var card: Card = cards.get(row.id)
		if card:
			if card.slot >= stable.size():
				stable.resize(card.slot + 1)
			stable[card.slot] = row
		else:
			remaining.append(row)
	for i in stable.size():
		if not stable[i] and remaining:
			stable[i] = remaining.pop_front()
	return stable


func _place_cards(rows: Array, still: bool) -> void:
	var shown: Dictionary[String, Card] = {}
	var next_ordered: Array[Card] = []
	for i in rows.size():
		if not rows[i]:
			continue
		var row: Dictionary = rows[i]
		var id: String = row.id
		var card: Card = cards.get(id)
		if not card:
			card = Card.new()
			_face.add_child(card)
			card.position = slot(i)
			if not still:
				card.position.z += 0.05
				card.move_to(slot(i), false)
		elif card.slot != i:
			card.move_to(slot(i), still)
		card.slot = i
		shown[id] = card
		next_ordered.append(card)
		cards.erase(id)
	for id in cards:
		cards[id].leave(still)
	cards = shown
	ordered = next_ordered


# Each row turns on a horizontal spindle. The cam pushes the plates forward
# as they turn, clearing the wood behind them. Only the face toward the eye
# is shown, including when the reader looks down at a steep angle.
func _rotate_page(progress: float, direction: int) -> void:
	for incoming: bool in [false, true]:
		for card: Card in ordered if incoming else _outgoing:
			var delay := floorf(card.slot / 2.0) * 0.075
			var t := smoothstep(delay, delay + 0.775, progress)
			var angle := direction * PI * t
			card.rotation.x = angle - direction * PI if incoming else angle
			card.position.z = slot(card.slot).z + absf(sin(angle)) * 0.128
			var view := _eye.global_position - card.global_position if is_instance_valid(_eye) else _face.global_basis.z
			card.visible = card.global_basis.z.dot(view) > 0.0


func finish_turn() -> void:
	if not _turn:
		return
	_turn.kill()
	_turn = null
	for old in _outgoing:
		old.hide()
		old.queue_free()
	_outgoing.clear()
	for card in ordered:
		card.rotation.x = 0
		card.position = slot(card.slot)
		card.show()


func _turn_page(rows: Array, direction: int) -> void:
	finish_turn()
	_outgoing.assign(ordered)
	for card in _outgoing:
		card.move_to(slot(card.slot), true)
	cards.clear()
	_place_cards(rows, true)
	_rotate_page(0, direction)
	_turn = create_tween()
	_turn.tween_method(_rotate_page.bind(direction), 0.0, 1.0, 0.46)
	_turn.tween_callback(finish_turn)


## `pc` names the room's PC in a notice.
func show_board(frame: Dictionary, pc: String, still: bool) -> void:
	var rows: Array = frame.cards
	var frame_page: int = frame.get("page", 0)
	var frame_pages: int = frame.get("pages", 1)
	# A page that vanished is a refresh, not a deliberate page turn.
	var reading := (page == frame_page or page >= frame_pages) and _being_read()
	var layout := _keep_slots(rows) if reading else rows
	_pending_order = layout != rows
	still = still or not nearby or reading
	if page != frame_page and page < frame_pages and not still and not _frame.is_empty():
		_turn_page(rows, signi(frame_page - page))
	else:
		if _turn and (page != frame_page or not nearby):
			finish_turn()
		_place_cards(layout, still or _frame.is_empty() or _turn != null)
	_frame = frame
	page = maxi(0, frame_page)
	pages = maxi(1, frame_pages)
	var count: int = frame.get("more", 0)
	if pages > 1:
		var pager := "‹ %d / %d ›" % [page + 1, pages]
		_more.text = "%s  +%d more" % [pager, count] if count else pager
	else:
		_more.text = "+%d more" % count if count else ""
	var stale: bool = frame.get("stale", false)
	var notice: String = NOTICES.get(frame.get("notice", ""), UNREADABLE if stale and rows.is_empty() else "")
	_note.text = notice % pc if notice.contains("%s") else notice
	_note.position = Vector3(-0.945, FOOT, 0) if rows else Vector3.ZERO
	_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if rows else HORIZONTAL_ALIGNMENT_CENTER
	_ink(still)
	if _fade > 0:
		fade(_fade)


## Without a live link the last cards stay, dimmed.
func set_lost(lost: bool, still: bool) -> void:
	if lost != _lost:
		_lost = lost
		_ink(still)


func _ink(still: bool) -> void:
	var stale: bool = _frame.get("stale", false)
	for row: Dictionary in _frame.get("cards", []):
		cards[row.id].show_card(row, _lost or stale, still)


## Leaves with the shell in the office overview, including cards that arrive meanwhile.
func fade(amount: float) -> void:
	_fade = amount
	visible = amount < 1.0
	_light.light_energy = GLOW * (1.0 - amount)
	for part: GeometryInstance3D in find_children("*", "GeometryInstance3D", true, false):
		part.transparency = amount
