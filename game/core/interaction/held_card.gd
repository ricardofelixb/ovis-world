extends CanvasLayer

## A pull request card in the player's hand. It leaves its slot, turns over once
## on the way and shows what is printed on its back. The card has a small world
## of its own in front of the office, seen through the same lens, so nothing in
## the room can cut into it or put it in the dark.

## The player picked a card up or let it go. The flight back doesn't hold them.
signal holding_changed
signal returned
## The player stepped to another card on the same board while holding one.
signal stepped(card_id: String)

const SessionState = preload("res://core/session.gd")
const Boards = preload("res://core/presentation/pr_boards.gd")
const PrBoard = preload("res://core/presentation/pr_board.gd")
const Card = preload("res://core/presentation/pr_card.gd")
const Details = preload("res://core/presentation/pr_details.gd")
const View = preload("res://core/terminal/terminal_view.gd")
const OPEN_SECONDS := 0.4
const CLOSE_SECONDS := 0.32
const SITE := "https://github.com/"
const DESIGN := Vector2(1280, 720)
const FACE := 0.0075 # The print, just above the plate.

static var _serial := 0

var open_url: Callable = func(url: String) -> Error: return OS.shell_open(url)
var holding := false
var details := Details.new()
var _session: SessionState
var _boards: Boards
var _eye: Camera3D
var _board: PrBoard
var _card: Card
var _card_id := ""
var _request := ""
var _detail := {}
var _flight := 0.0
var _reach := 0.5
var _floor := 0
var _pending_step := -999
var _office := ColorRect.new()
var _picture := TextureRect.new()
var _world := SubViewport.new()
var _lens := Camera3D.new()
var _hand := Node3D.new()
var _front := Card.new()
var _back := Node3D.new()
var _lamp := Card.new()
var _print := SubViewport.new()
var _sheet := MeshInstance3D.new()
var _boxes: Array[MeshInstance3D] = []


func setup(session: SessionState, boards: Boards, eye: Camera3D) -> void:
	_session = session
	_boards = boards
	_eye = eye
	layer = 4
	hide()
	set_process(false)
	_build()
	_session.link.received.connect(_received)
	_boards.changed.connect(revalidate)
	get_viewport().size_changed.connect(_fit)


func _build() -> void:
	var haze := ShaderMaterial.new()
	haze.shader = preload("held_card.gdshader")
	_office.material = haze
	for layer_part: Control in [_office, _picture]:
		add_child(layer_part)
		layer_part.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		layer_part.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_world)
	_world.own_world_3d = true
	_world.transparent_bg = true
	_world.msaa_3d = Viewport.MSAA_4X
	_picture.texture = _world.get_texture()
	var light := Environment.new()
	light.background_mode = Environment.BG_COLOR
	light.background_color = Color("6b5138")
	light.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	light.ambient_light_color = Color("f4e9dc")
	light.ambient_light_energy = 0.42
	_lens.environment = light
	_world.add_child(_lens)
	var key := DirectionalLight3D.new()
	key.light_color = Color("ffdaab")
	key.light_energy = 0.65
	key.rotation_degrees = Vector3(-42, -28, 0)
	_lens.add_child(key)
	_world.add_child(_hand)
	_hand.add_child(_front)
	_hand.add_child(_back)
	_back.rotation.x = PI
	for finish: Material in [PrBoard.Joinery.WOOD, PrBoard.Joinery.BRASS, Card._mesh("plate").surface_get_material(0)]:
		var part := MeshInstance3D.new()
		part.material_override = finish
		_back.add_child(part)
		_boxes.append(part)
	_back.add_child(_lamp)
	_lamp.strip(Vector2(0.338, 0), 0.7)
	_lamp.scale.z = 0.35 # Up close, a deep lens looks off centre in its bezel.
	_lamp.position.z = 0.0045
	add_child(_print)
	_print.transparent_bg = true
	_print.disable_3d = true
	_print.size_2d_override_stretch = true
	_print.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_print.add_child(details)
	var ink := StandardMaterial3D.new()
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ink.blend_mode = BaseMaterial3D.BLEND_MODE_PREMULT_ALPHA
	ink.albedo_texture = _print.get_texture()
	ink.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	_sheet.mesh = QuadMesh.new()
	_sheet.material_override = ink
	_back.add_child(_sheet)


func open(board: PrBoard, id: String) -> void:
	var card: Card = board.cards.get(id)
	if holding or not card or _boards.room_of(board).is_empty():
		return
	_drop()
	board.finish_turn()
	_board = board
	_card = card
	_card_id = id
	_floor = _boards.floor_number
	_detail = {}
	_pending_step = -999
	details.arrange(card.data.has("full"))
	_card.hide()
	_show(true)
	show()
	_print.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_hold(true)


## Sends the card back to its slot. The player is free at once.
func close() -> void:
	if holding:
		_hold(false)


func _hold(on: bool) -> void:
	holding = on
	if on:
		_ask()
	else:
		_end_request()
	set_process(true)
	if _session.reduced_motion:
		_process(1)
	holding_changed.emit()


func _ask() -> void:
	var room := _boards.room_of(_board)
	_serial += 1
	_request = "pr-%d" % _serial
	var frame := {"v":1, "type":"prs.open", "id":_request, "machine_id":room[0], "workspace_id":room[1], "card_id":_card_id}
	if details.full:
		frame.full = true
	_session.link.send(frame)


func _end_request() -> void:
	if _request and _session.link.state == SessionState.Link.State.READY:
		_session.link.send({"v":1, "type":"prs.close", "id":_request})
	_request = ""


# Nothing to fly back to, or already there.
func _drop() -> void:
	if not visible:
		return
	hide()
	set_process(false)
	_print.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_world.size = Vector2i(2, 2) # Keeps no screen-sized buffers while nothing is held.
	if is_instance_valid(_card):
		_card.show()
	_end_request()
	_card = null
	_flight = 0.0
	_pending_step = -999
	if holding:
		holding = false
		holding_changed.emit()


## Follows the card's pull request, and lets go when its card or the link has gone.
func revalidate() -> void:
	if not visible:
		return
	var link := _session.link
	if link.state != SessionState.Link.State.READY or link.host_state not in ["", "connected"] \
		or _boards.floor_number != _floor or not is_instance_valid(_board):
		_drop()
		return
	if _pending_step != -999 and holding and _board.cards.get(_card_id) != _card and not _board.ordered.is_empty():
		var edge := _pending_step
		_pending_step = -999
		_switch_to(_board.ordered[0] if edge == 0 else _board.ordered[-1])
		return
	if not is_instance_valid(_card) or _board.cards.get(_card_id) != _card:
		_drop()
	else:
		_show(false)


func _received(frame: Dictionary) -> void:
	if visible and frame.type == "prs.detail" and frame.id == _request:
		_detail = frame
		_show(false)


func _show(fresh: bool) -> void:
	var still := fresh or _session.reduced_motion
	if fresh:
		_lamp.data = {}
	for face: Card in [_front, _lamp]:
		face.show_card(_card.data, _card.dimmed, still)
	var keys: Array[String] = [_session.comfort.key_label("activate"), _session.comfort.key_label("interact")]
	var multi := is_instance_valid(_board) and (_board.ordered.size() > 1 or _board.pages > 1)
	details.show_card(_card.data, _detail, keys, multi)
	_fit()


func step(delta: int) -> bool:
	if not holding or not is_instance_valid(_board) or _board.ordered.is_empty():
		return false
	var index := _board.ordered.find(_card)
	if index < 0:
		return false
	var target := index + delta
	if target >= 0 and target < _board.ordered.size():
		_switch_to(_board.ordered[target])
		return true
	if _board.pages > 1 and _boards.page_board(_board, 1 if delta > 0 else -1):
		_pending_step = 0 if delta > 0 else -1
		return true
	if _board.pages <= 1 and _board.ordered.size() > 1:
		_switch_to(_board.ordered[posmod(target, _board.ordered.size())])
		return true
	return false


func _switch_to(next_card: Card) -> void:
	if not is_instance_valid(next_card) or next_card == _card:
		return
	if is_instance_valid(_card):
		_card.show()
	_end_request()
	_board.finish_turn()
	_card = next_card
	_card_id = next_card.data.id
	_detail = {}
	_pending_step = -999
	details.arrange(_card.data.has("full"))
	_card.hide()
	_show(true)
	_ask()
	stepped.emit(_card_id)


# One pixel of print is one pixel on screen, so the text stays as sharp as any label.
func _fit() -> void:
	if not is_instance_valid(_card):
		return
	var screen := get_viewport().get_visible_rect().size
	var unit := minf(screen.x / DESIGN.x, screen.y / DESIGN.y) * clampf(_session.comfort.number("card_scale") / 100.0, 1.0, 1.2)
	var pixels := 2 * Vector2i((Vector2(details.card_size()) * unit / 2).round())
	_world.size = Vector2i(screen)
	_print.size = pixels
	_print.size_2d_override = details.card_size()
	details.size = details.card_size()
	var pixel := Card.SIZE.x / pixels.x
	var size := Vector2(pixels) * pixel
	_reach = pixel * screen.y / 2 / tan(deg_to_rad(_eye.fov) / 2)
	if (_sheet.mesh as QuadMesh).size != size:
		(_sheet.mesh as QuadMesh).size = size
		_sheet.position.z = FACE
		for i in 3:
			var rim: float = [0.0, 0.008, 0.012][i]
			var plate := Vector3(size.x - 2 * rim, size.y - 2 * rim, 0.008 + 0.002 * i)
			_boxes[i].mesh = Card.Fittings.plate(plate, 0.026 - rim, _boxes[i].material_override)
	_lamp.position.y = size.y / 2 - 0.058
	_pose()


func _process(delta: float) -> void:
	_flight = move_toward(_flight, 1.0 if holding else 0.0, delta / (OPEN_SECONDS if holding else CLOSE_SECONDS))
	if not holding and is_zero_approx(_flight):
		_drop()
		returned.emit()
		return
	_pose()
	if holding and _flight >= 1.0:
		set_process(false)


func _pose() -> void:
	if not is_instance_valid(_card):
		return
	var along := smoothstep(0.0, 1.0, _flight)
	_lens.global_transform = _eye.global_transform
	_lens.fov = _eye.fov
	_lens.near = _eye.near
	var held := _eye.global_transform.translated_local(Vector3(0, 0, -_reach - FACE))
	var arc := sin(PI * along)
	var grip := _card.global_transform.interpolate_with(held, along)
	grip.origin += _eye.global_basis.y * 0.065 * arc
	_hand.global_transform = grip.rotated_local(Vector3.BACK, 0.078 * arc).rotated_local(Vector3.LEFT, PI * along)
	# Each side is only there while it faces the player, so no print is ever mirrored.
	var front := _hand.global_basis.z.dot(_lens.global_position - _hand.global_position) > 0
	_front.visible = front
	_back.visible = not front
	(_office.material as ShaderMaterial).set_shader_parameter(&"amount", along)


func _turn_back() -> void:
	if holding:
		close()
	else:
		_hold(true)


func _input(event: InputEvent) -> void:
	if not visible or not _session.has_input_focus:
		return
	var put_back := event.is_action_pressed("interact") or event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out")
	if not holding and not put_back:
		return # Already free to walk on.
	get_viewport().set_input_as_handled()
	if put_back:
		_turn_back()
	elif event.is_action_pressed("activate", false, true):
		_browse()
	elif event.is_action_pressed("ui_left", true) or event.is_action_pressed("ui_right", true):
		step(-1 if event.is_action_pressed("ui_left", true) else 1)
	elif _threads_toggle_pressed(event):
		details.toggle_threads()
	else:
		_scroll(event)


func _threads_toggle_pressed(event: InputEvent) -> bool:
	var key := event as InputEventKey
	return key != null and key.pressed and not key.is_echo() and key.keycode == KEY_T \
		and not key.ctrl_pressed and not key.alt_pressed and not key.meta_pressed


func _browse() -> void:
	var url: String = _detail.get("url", "")
	if url.begins_with(SITE) and View.safe_url(url) and open_url.is_valid():
		open_url.call(url)


func _scroll(event: InputEvent) -> void:
	var wheel := event as InputEventMouseButton
	if wheel and wheel.pressed and wheel.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		details.scroll(-1 if wheel.button_index == MOUSE_BUTTON_WHEEL_UP else 1)
	elif event.is_action_pressed("ui_down", true) or event.is_action_pressed("ui_up", true):
		details.scroll(0.5 if event.is_action_pressed("ui_down", true) else -0.5)
	elif event.is_action_pressed("ui_page_down", true) or event.is_action_pressed("ui_page_up", true):
		details.scroll_page(1 if event.is_action_pressed("ui_page_down", true) else -1)


func _exit_tree() -> void:
	var viewport := get_viewport()
	if viewport and viewport.size_changed.is_connected(_fit):
		viewport.size_changed.disconnect(_fit)
	if _session and _session.link.received.is_connected(_received):
		_session.link.received.disconnect(_received)
