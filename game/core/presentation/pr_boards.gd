extends Node

## A board has new cards.
signal changed

## Hangs one pull request board per office room and keeps the companion told
## which workspaces are on this floor. Asks nothing while nobody can look.

const SessionState = preload("res://core/session.gd")
const PrBoard = preload("pr_board.gd")
const MAX_AHEAD := 16

var boards: Array[PrBoard] = []
var floor_number := 0
var _session: SessionState
var _rooms: Array[Array] = []
var _pages: Array[int] = []
var _pc := ""
var _live := false
var _ahead := []
var _sent := {}


func mount(session: SessionState, room: Node3D, places: Array[Vector3] = []) -> void:
	_session = session
	for place: Vector3 in places:
		var board := PrBoard.new()
		board.name = "PrBoard%d" % (boards.size() + 1)
		board.position = Vector3(place.x, 0, place.z)
		board.rotation_degrees.y = place.y
		room.add_child(board)
		boards.append(board)
		_rooms.append([])
		_pages.append(0)
	session.link.received.connect(_received)
	session.input_focus_changed.connect(_on_input_focus_changed)


func _on_input_focus_changed(_active: bool) -> void:
	_watch()


## `rooms` holds each room's [machine, workspace], or [] when it is vacant.
## `ahead` names the PCs of the other floors, so their boards are full on arrival.
func show_rooms(rooms: Array[Array], number: int, pc: String, live: bool, ahead: Array = []) -> void:
	floor_number = number
	_pc = pc
	_live = live
	_ahead = ahead.slice(0, MAX_AHEAD)
	for i in boards.size():
		if rooms[i] != _rooms[i]:
			boards[i].clear()
			_pages[i] = 0
		boards[i].set_lost(not live, _session.reduced_motion)
	_rooms = rooms
	_watch()


## The board's [machine, workspace], or [] when its room is vacant.
func room_of(board: PrBoard) -> Array:
	return _rooms[boards.find(board)]


func awaiting_page(board: PrBoard) -> bool:
	var index := boards.find(board)
	return index >= 0 and _pages[index] != board.page


func set_page(board: PrBoard, next_page: int) -> bool:
	var index := boards.find(board)
	if index < 0 or _rooms[index].is_empty() or board.pages <= 1:
		return false
	var target := clampi(next_page, 0, board.pages - 1)
	# A wheel burst must not outrun the host and let an old reply rewind the page.
	if target == _pages[index] or board.page != _pages[index]:
		return false
	_pages[index] = target
	_watch()
	return true


func page_board(board: PrBoard, delta: int) -> bool:
	var index := boards.find(board)
	if index < 0:
		return false
	return set_page(board, _pages[index] + delta)


func _watch() -> void:
	if _session.link.state != SessionState.Link.State.READY:
		_sent = {} # A new peer knows nothing.
		return
	var rooms := []
	for i in _rooms.size():
		var room: Array = _rooms[i]
		if room and not str(room[0]).strip_edges().is_empty() and not str(room[1]).strip_edges().is_empty():
			var entry := {"machine_id":room[0], "workspace_id":room[1]}
			if i < _pages.size() and _pages[i] > 0:
				entry["page"] = _pages[i]
			if entry not in rooms:
				rooms.append(entry)
	var frame := {"v":1, "type":"prs.watch", "rooms":rooms, "paused":not _live or not _session.has_input_focus}
	if _ahead:
		frame["ahead"] = _ahead
	if frame == _sent or (_sent.is_empty() and (rooms.is_empty() or frame.paused)):
		return
	_sent = frame
	_session.link.send(frame)


func _received(frame: Dictionary) -> void:
	if frame.type != "prs.board":
		return
	for i in boards.size():
		if _rooms[i] == [frame.machine_id, frame.workspace_id]:
			var page_num: int = frame.get("page", 0)
			var count: int = frame.get("pages", 1)
			# An old status frame can arrive between the request and the new page.
			if awaiting_page(boards[i]) and page_num != clampi(_pages[i], 0, maxi(0, count - 1)):
				continue
			_pages[i] = maxi(0, page_num)
			boards[i].show_board(frame, _pc, _session.reduced_motion)
	changed.emit()


func _exit_tree() -> void:
	if _session:
		if _session.link.received.is_connected(_received):
			_session.link.received.disconnect(_received)
		if _session.input_focus_changed.is_connected(_on_input_focus_changed):
			_session.input_focus_changed.disconnect(_on_input_focus_changed)
		_rooms.clear()
		_ahead.clear()
		_watch()
