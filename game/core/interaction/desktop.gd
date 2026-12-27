extends Node3D

const SessionState = preload("res://core/session.gd")
const AudioDirector = preload("res://core/audio/audio_director.gd")
const Occlusion = preload("res://core/audio/occlusion.gd")
const FloorPlan = preload("res://worlds/shared/floor_plan.gd")
const Target = preload("interactable.gd")
const Pointer = preload("pointer.gd")
const LeadUpdates = preload("lead_updates.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const WorldContract = preload("res://core/world_contract.gd")
const DESK_MAX_DISTANCE := 12.0
const SPRINT_FOV := 4.0
const MAX_JUMP_HISTORY := 32
# Delay only the roaming prompt. Tab and activation stay instant.
const GAZE_DWELL_SECONDS := 0.15
const LEAD_GAZE_DWELL_SECONDS := 0.55
const LEAD_GAZE_MIN_DISTANCE := 2.5
# Leave the left blotter clear even from the 1.5 m approach point.
const AGENT_BOUNDS_CENTER := Vector3(0.27, 1.11, -0.31)
const AGENT_BOUNDS_SIZE := Vector3(1.62, 1.14, 1.42)
const VACANT_BOUNDS_CENTER := Vector3(0.08, 1.04, 0.06)
const VACANT_BOUNDS_SIZE := Vector3(1.06, 0.72, 0.64)
const CARD_MAX_DISTANCE := 3.2
var _outbound := ""
var _outbound_identity := []
var breaks := preload("breaks.gd").new()
var pointer := Pointer.new()
var walk := preload("walk.gd").new()
const Rig = preload("res://xr/rig.gd")
signal xr_frame(delta: float)
var rig: Rig
var eye: Camera3D
# XR travel owns the cover and placement; Desktop still validates the live target.
var xr_cover: Callable # () -> void; call _visit() once covered
var xr_place: Callable # (target: Target, approach: Vector3) -> bool
var xr_landed: Callable # Run only after the covered placement succeeds.
var _jump_from := ""
var _motion_blur := preload("motion_blur.gd").new()
var _desk_focus := preload("res://worlds/shared/desk_focus.gd").new()
var _floor_plan: FloorPlan
var _fade := preload("travel_fade.gd").new()
var _ride := preload("res://core/arrival/floor_transition.gd").new()
var lift := preload("res://core/arrival/lift.gd").new()
var feedback := preload("feedback.gd").new()
var audio: AudioDirector
var terminal := preload("res://core/terminal/desk_input.gd").new()
var gaze_voice := preload("gaze_voice.gd").new()
var notice := preload("lead_notice.gd").new()
var indicator := preload("alert_indicator.gd").new()
var _card: CanvasLayer
var _board: Board
const Binder = preload("res://core/presentation/desk_binder.gd")
const PrBoard = preload("res://core/presentation/pr_board.gd")
const PrCard = preload("res://core/presentation/pr_card.gd")
var picker := preload("res://core/arrival/floor_picker.gd").new()
var palette := preload("agent_palette.gd").new()
var usage := preload("usage.gd").new()
const Notebook = preload("res://core/presentation/notebook.gd")
var _books: Array[Target] = []
var _rests: Array[Target] = []
var _stations: Dictionary[int, Notebook] = {}
var notes := preload("notes.gd").new()
var overview := preload("office_overview.gd").new()
var _binder: Binder
var _people: Dictionary[String, Target] = {}
var _vacancies: Dictionary[int, Target] = {}
var hire := preload("hire_card.gd").new()
var dismiss := preload("dismiss_card.gd").new()
var held := preload("held_card.gd").new()
var viewer := preload("res://core/files/file_viewer.gd").new()
var _cards: Dictionary[PrCard, Target] = {}
var _page_targets: Array[Target] = []
var _aimed: PrCard
var _focused_board: PrBoard
var _focused_id := ""
var _focused_slot := 0:
	set(value):
		_focused_slot = value
		var card := _focused_board.card_at(value) if _focused_board else null
		_focused_id = card.data.id if card else ""
var _pending_board_focus: PrBoard
var _board_page_edge := -999
var _lift_panel: Target
var _rows: Target
var _panel: Target
var _seat: Camera3D
var _arrival: Node3D
var _goal: Target
var _aim: Target
var _tab_prompt := false
var _gaze_target: Target
var _gaze_dwell := 0.0
var _jump_key := ""
var _jump_stamp: Array = []
var _last_hop_key := ""
var _hop_floor := 0
var _hop_origin := ""
var _hop_last := ""
var _hop_heading := 1
var _hop_progress := 0
var _pending_hop: Array = []


class _HopLead:
	var key := ""
	var floor_number := 0
	var room := -1
	var workspace: Array[String] = []

	func _init(agent_key: String, floor_num: int, room_num: int, project: Array[String]) -> void:
		key = agent_key
		floor_number = floor_num
		room = room_num
		workspace = project
var _back_history: Array[String] = []
var _forward_history: Array[String] = []
var _playing := false
var _captured := false
var _drag := false
var _turned := false
@onready var _session := get_node("/root/Session") as SessionState
@onready var _prefs := _session.comfort


func setup(room: Node3D, user: Node3D, settings: CanvasLayer, binder: Binder, xr: Rig = null) -> void:
	rig = xr
	_card = settings
	_binder = binder
	_board = binder.board
	var profile := WorldContract.profile_of(room)
	_floor_plan = profile.floor_plan if profile.floor_plan else FloorPlan.new()
	Occlusion.configure(_floor_plan)
	add_child(walk)
	walk.setup(user, user.get_child(0) as Camera3D, _floor_plan)
	eye = rig.eye if rig else walk.eye
	add_child(_motion_blur)
	_motion_blur.setup(walk.eye)
	if rig:
		rig.cancelled.connect(_cancel)
	else:
		eye.make_current()
	if not rig and room.has_node("WorldEnvironment"):
		var env := room.get_node("WorldEnvironment") as WorldEnvironment
		if env and env.camera_attributes is CameraAttributesPractical:
			_desk_focus.setup(walk.eye, env)
	walk.arrived.connect(_arrived)
	add_child(_fade)
	_fade.covered.connect(func() -> void:
		_motion_blur.reset()
		_desk_focus.clear()
		_visit()
		# Settle the destination's lens before reveal. Only a glance while roaming waits for dwell.
		var gaze: Target = null if walk.seated else _hit(Pointer.GamepadPointer.ray(walk.eye))
		_update_focus(_desk_focus.DWELL + _desk_focus.EASE_SECONDS, gaze, true))
	add_child(_ride)
	_card.visibility_changed.connect(_ride.hide)
	_arrival = WorldContract.find_anchor(room, "arrival")
	# Doors are opaque here (or there are none in reduced motion): step out
	# of the lift like the first arrival. Alert jumps keep their own pose.
	_ride.arrived.connect(func() -> void:
		if not rig:
			walk.arrive(_arrival.global_transform)
		if audio:
			audio.lift_opened()
		_announce_floor())
	_session.link.state_changed.connect(_interrupt_visit)
	_prefs.changed.connect(_interrupt_visit)
	walk.duck_changed.connect(_prefs.mix)
	walk.footstep.connect(func(surface: String) -> void: feedback.play_step(surface, walk.step_intensity, walk.foot))
	_prefs.changed.connect(_apply)
	_apply()
	add_child(feedback)
	feedback.setup(_prefs)
	_card.visibility_changed.connect(_on_settings_visibility_changed)
	add_child(lift)
	var updates := LeadUpdates.new()
	add_child(updates)
	updates.setup(_session)
	var sky := room.get_node_or_null("Atmosphere")
	if sky:
		audio = AudioDirector.new()
		audio.name = "AudioDirector"
		add_child(audio)
		var weather: AudioDirector.Weather = sky.get("weather")
		var clock: AudioDirector.TimeOfDay = sky.get("clock")
		audio.mount(room, weather, clock)
		gaze_voice.speaker.zone_send = audio.zone_send_at
		audio.desk_for_agent = binder.desk_for_agent
		audio.bind_events(_session, _board, feedback.caption, updates, notice.finish_announced)
		audio.bind_room_typing(binder)
		lift.opened.connect(audio.lift_opened)
	add_child(notice)
	notice.setup(_session, updates, _binder)
	notice.jump_requested.connect(_jump_to)
	add_child(indicator)
	indicator.setup(_session, _binder, notice, eye)
	lift.start(room, user, eye, _session.link, rig)
	add_child(terminal)
	terminal.setup(_session)
	gaze_voice.name = "GazeVoice"
	add_child(gaze_voice)
	gaze_voice.setup(_session, binder)
	gaze_voice.room_names = profile.room_names
	gaze_voice.engaged.connect(_acknowledge_lead)
	gaze_voice.mic.tick.connect(feedback.play.bind("click"))
	_session.input_focus_changed.connect(_on_input_focus_changed)
	_card.visibility_changed.connect(terminal.close)
	terminal.stand_requested.connect(func() -> void:
		_cancel()
		walk.stop())
	terminal.dismiss_requested.connect(_open_dismiss_seated)
	terminal.file_requested.connect(_open_file)
	terminal.mic.tick.connect(feedback.play.bind("click"))
	add_child(breaks)
	breaks.binder = binder
	breaks.requested.connect(_move_lead)
	breaks.hire_requested.connect(hire.open)
	breaks.unavailable.connect(feedback.caption)
	breaks.visibility_changed.connect(_menu_visibility_changed)
	add_child(hire)
	hire.setup(_session, binder)
	hire.visibility_changed.connect(_sync_cursor)
	add_child(dismiss)
	dismiss.setup(_session, binder)
	dismiss.visibility_changed.connect(_sync_cursor)
	dismiss.dismissed.connect(_on_dismissed)
	add_child(viewer)
	viewer.setup(_session, binder)
	viewer.visibility_changed.connect(_sync_cursor)
	add_child(held)
	held.setup(_session, binder.pr_boards, walk.eye)
	held.holding_changed.connect(_menu_visibility_changed)
	held.stepped.connect(_on_card_stepped)
	held.returned.connect(feedback.play.bind("seat"))
	for board in binder.pr_boards.boards:
		board.struck.connect(feedback.play.bind("stamp"))
	binder.pr_boards.changed.connect(_refresh_cards)
	add_child(picker)
	# Shots and offline fixtures have no mounted launcher. They can inject a
	# preference without ever reading or writing the player's directory.
	var launcher := _session._launcher
	if launcher and launcher.is_inside_tree() and not picker.preference:
		picker.preference = picker.StartingFloor.new(binder.seating)
	if picker.preference and (not launcher or not launcher.has_meta(&"starting_floor_checked")):
		if launcher:
			launcher.set_meta(&"starting_floor_checked", true)
		lift.restore(picker.preference)
		lift.opened.connect(_refresh, CONNECT_ONE_SHOT)
		picker.visibility_changed.connect(lift.cancel_restore, CONNECT_ONE_SHOT)
	picker.visibility_changed.connect(_sync_cursor)
	picker.cancelled.connect(_on_picker_cancelled)
	picker.chosen.connect(_travel)
	picker.new_workspace.connect(_open_new_workspace)
	add_child(usage)
	usage.setup(_session.link)
	palette.strip.usage = usage
	add_child(palette)
	palette.chosen.connect(_jump_to)
	palette.visibility_changed.connect(_menu_visibility_changed)
	add_child(notes)
	notes.setup(_session, walk.eye)
	notes.motion.cue.connect(feedback.play)
	if profile.playable:
		var lounge := Notebook.new(true)
		add_child(lounge)
		var meridian := profile.id == &"meridian"
		lounge.position = Notebook.MERIDIAN if meridian else Notebook.SHARED
		lounge.lamp(Vector3(-0.36, 0, -0.43) if meridian else Vector3(-0.43, 0, -0.50))
		_register_book(lounge, -1)
		for i in binder.pr_boards.boards.size():
			var stand := Notebook.new(false)
			binder.pr_boards.boards[i].add_child(stand)
			stand.position = Vector3(1.2, 0, 0)
			stand.rotation.y = -0.25
			_register_book(stand, i)
	notes.visibility_changed.connect(func() -> void:
		if walk.seated:
			terminal.suspend(notes.visible)
		_menu_visibility_changed())
	add_child(overview)
	overview.visibility_changed.connect(func() -> void:
		if not overview.visible:
			terminal.suspend(false)
		_menu_visibility_changed())
	overview.cancelled.connect(_close_overview.bind(false))
	overview.desk_chosen.connect(_overview_desk)
	var panel := room.get_node_or_null("lift_panel") as Node3D
	if panel:
		_lift_panel = _target("Choose floor", panel.global_position, Vector3(.44, .77, .16), panel.to_global(Vector3.BACK * 1.2) * Vector3(1, 0, 1))
		_lift_panel.tabbable = false
		_lift_panel.highlight(panel)
	pointer.walls.append_array(FloorPlan.partition_bounds(_floor_plan.opaque_partitions()))
	_rows = _target("Browse agents", _board.global_position, Vector3(2.3, 1.3, 0.1), profile.board_approach)
	_rows.tabbable = false
	_rows.focused.connect(_board.set_focused.bind(true))
	_rows.unfocused.connect(_board.set_focused.bind(false))
	_board.chosen.connect(_jump_to)
	_board.hovered.connect(feedback.hover)
	_board.paged.connect(_on_board_paged)
	_board.accepts_input = _board_input
	_rows.highlight(_board)
	var sign := Label3D.new()
	add_child(sign)
	sign.text = "S E T T I N G S"
	sign.modulate = Color("ffda92")
	sign.pixel_size = 0.0011
	sign.global_rotation.y = profile.settings_sign_rotation_y
	sign.global_position = profile.settings_sign_position
	_panel = _target("Settings", sign.global_position, Vector3(0.64, 0.52, 0.16), profile.settings_approach)
	_panel.tabbable = false
	_panel.hovered.connect(func() -> void: sign.modulate = Color.WHITE)
	_panel.unhovered.connect(func() -> void: sign.modulate = Color("ffda92"))
	_register_rest_seats(room)
	binder.changed.connect(_refresh)
	_refresh()


# Filter before the pointer ranks hits. Glass is transparent for desk tours,
# but a cushion on the other side must neither win nor mask another target.
class _RestSeat extends Target:
	var plan: FloorPlan
	var body: Node3D
	var view: Transform3D

	func available() -> bool:
		var here := body.global_position
		var cushion := bounds.get_center()
		if here.distance_to(cushion) > max_distance or here.distance_to(approach) > max_distance:
			return false
		var outside: bool = plan.call(&"is_outdoors", here)
		return outside and Occlusion.between(here, cushion) == Occlusion.Barrier.CLEAR

	func contact(origin: Vector3, ray: Vector3) -> Variant:
		var point: Variant = super.contact(origin, ray)
		if point == null or not available():
			return null
		var hit: Vector3 = point
		return hit if Occlusion.between(origin, hit) == Occlusion.Barrier.CLEAR else null


func _register_rest_seats(room: Node3D) -> void:
	if not _floor_plan.has_method(&"is_outdoors"):
		return
	for seat: Node3D in room.find_children("outdoor_seat_?*", "Node3D", true, false):
		var approach := seat.get_node_or_null(^"Approach") as Marker3D
		var view := seat.get_node_or_null(^"View") as Marker3D
		if not approach or not view:
			continue
		var target := _RestSeat.new(seat.global_position, Vector3(0.8, 0.45, 0.8))
		target.action = "Sit"
		target.approach = approach.global_position
		target.view = view.global_transform
		target.plan = _floor_plan
		target.body = walk.body
		target.tabbable = false
		target.max_distance = 3.0
		_bind_approach(target)
		_rests.append(target)


func _menu_visibility_changed() -> void:
	# Search and desk navigation both consume letters used for walking.
	for action: String in ["forward", "back", "left", "right"]:
		Input.action_release(action)
	_sync_cursor()


# Menus pause roaming, but stay seated until a destination is chosen.
func _pause_for_menu() -> void:
	lift.cancel_restore()
	_drag = false
	_unfocus_pr_board()
	if walk.seated:
		terminal.clear_input()
	else:
		_goal = null
		_aim = null
		_tab_prompt = false
		walk.stop()


func _open_floors() -> void:
	if _binder.floors.is_empty():
		return
	_pause_for_menu()
	picker.open(_binder.current_floor, _binder.floors, _session.reduced_motion)


func _open_agents() -> void:
	var current := _current_agent_key()
	_pause_for_menu()
	usage.refresh()
	palette.open(_session.visible_agents(), _binder.seating, _binder.floors, _binder.stale, _session.reduced_motion, current)


func _feet() -> Vector3:
	if not rig:
		return walk.body.global_position
	var feet := eye.global_position
	feet.y = walk.global_position.y
	return feet


func _current_agent_key() -> String:
	if (walk.seated or rig) and not _session.desk_agent_key.is_empty():
		return _session.desk_agent_key
	var gazed := _hit(Pointer.GamepadPointer.ray(eye))
	if gazed and gazed.desk and not gazed.key.is_empty():
		for station in _binder.stations:
			if station.desk == gazed.desk and not station.key.is_empty():
				if _feet().distance_squared_to(station.desk.to_global(Vector3(0, 0, 1.0))) <= 2.25 * 2.25:
					return station.key
				break
	var closest_key := ""
	var closest_dist := 1.65 * 1.65
	for station in _binder.stations:
		if station.key.is_empty() or not station.desk:
			continue
		var d := _feet().distance_squared_to(station.desk.to_global(Vector3(0, 0, 1.0)))
		if d < closest_dist:
			closest_dist = d
			closest_key = station.key
	return closest_key


func _register_book(station: Notebook, room: int) -> void:
	var target := Target.new(station.book.global_position, Vector3(0.36, 0.36, 0.36))
	target.action = "Open notebook"
	target.room = room
	target.tabbable = false
	target.max_distance = 5.0 if room < 0 else CARD_MAX_DISTANCE
	target.highlight(station.book)
	target.activated.connect(_open_notes.bind(room))
	_books.append(target)
	_stations[room] = station


func _open_notes(room: int, all := false) -> void:
	var workspace := ""
	if room >= Binder.ROOM_COUNT and not _binder.stale:
		var lead := _binder.seating.lead_for(_session.desk_agent_key)
		var agent: Dictionary = _session.mirror.agents.get(lead, {})
		workspace = Board.display_name(agent.get("workspaceLabel"), agent)
	elif room >= 0 and room < Binder.ROOM_COUNT and _binder.current_floor <= _binder.floors.size() and not _binder.stale:
		workspace = _binder.floors[_binder.current_floor - 1].rooms[room]
	_pause_for_menu()
	var station: Notebook = _stations.get(room, _stations.get(-1))
	notes.open(workspace, all, station)


func _open_overview() -> void:
	if rig or _binder.stations.is_empty() or picker.visible or palette.visible or held.holding:
		return
	_pause_for_menu()
	if walk.seated:
		terminal.suspend(true)
	elif not walk.resting:
		_cancel()
		pointer.select(null)
	overview.open(_binder, walk.eye)


# Cancel keeps an untouched seat; after a floor flip it returns there standing.
func _close_overview(immediate := true) -> void:
	if not overview.visible:
		return
	if overview.flipped:
		_cancel()
		walk.step(walk.SIT_SECONDS, Vector2.ZERO)
		var origin := overview.origin()
		if origin and origin != _binder.current_floor:
			_binder.travel(origin)
			_announce_floor()
	if immediate:
		overview.close()
	else:
		overview.return_to_eye()


func _overview_desk(number: int) -> void:
	var key := _binder.stations[number - 1].key
	var vacancy: Target = _vacancies.get(number)
	if number > Binder.Seating.DESKS and key:
		overview.close()
		breaks.toggle(key)
		return
	if not key.is_empty():
		_jump_to(key)
	elif vacancy:
		_fade_to(vacancy)
	if _fade.visible:
		overview.dive(number)
	elif overview.visible:
		# Already seated here, or the destination is no longer live.
		overview.return_to_eye()


func _move_lead(key: String, destination: int, visit: bool) -> void:
	var occupant := _binder.seating.occupant(_binder.current_floor, destination)
	_cancel()
	walk.stop()
	# Standing up can release a pinned floor and repack the target desk.
	if occupant != _binder.seating.occupant(_binder.current_floor, destination) \
			or not _binder.move_lead(key, destination, walk.get_navigation_map()):
		feedback.caption("Seat unavailable")
		return
	if destination <= Binder.Seating.DESKS:
		if visit and _people.has(key):
			_fade_to(_people[key])
	else:
		_outbound = key
		_outbound_identity = _binder.identity(key)
		feedback.caption("On break   ·   E at the laptop to talk")


func _fade_to(target: Target) -> void:
	lift.cancel_restore()
	_cancel()
	walk.stop()
	pointer.select(target)
	_goal = target
	_aim = target
	_fade.start(_session.reduced_motion)


func _on_picker_cancelled() -> void:
	if _lift_panel and pointer.active == _lift_panel:
		_cancel()


func _travel(number: int) -> void:
	if _ride.visible:
		return
	lift.cancel_restore()
	if number == _binder.current_floor:
		if _lift_panel and pointer.active == _lift_panel:
			_cancel()
		return
	# Leaving a desk can pack its floor away and renumber the ones above.
	var destination := _binder.seating.bookmark(number)
	_cancel()
	number = _binder.seating.find_floor(destination, true)
	pointer.select(null)
	walk.stop()
	_drag = false
	_clear_hop_tour()
	if number == _binder.current_floor:
		_announce_floor()
		return
	_ride.start(_binder, number, _session.reduced_motion, feedback.caption_space())
	if _ride.visible:
		_desk_focus.clear()
		feedback.caption("[Lift doors sliding]")


func _open_new_workspace(number: int) -> void:
	# Leaving a desk can renumber floors. The card checks drive access again by machine.
	var machine_id := _binder.drive_machine(number)
	_cancel()
	pointer.select(null)
	walk.stop()
	_drag = false
	if machine_id.is_empty():
		return
	hire.open_new_workspace(machine_id)


func _announce_floor() -> void:
	var number := _binder.current_floor
	feedback.caption(picker.arrival(number, _binder.floors[number - 1], _prefs.number("caption_size")))


func _refresh() -> void:
	var start := lift.destination(_binder.current_floor)
	if start and start != _binder.current_floor:
		_binder.travel(start)
		if lift.done:
			_announce_floor()
		return
	lift.floor_number = _binder.current_floor
	if _binder.current_floor != _hop_floor:
		_clear_hop_tour()
		_hop_floor = _binder.current_floor
	if picker.visible:
		picker.update_floors(_binder.current_floor, _binder.floors)
	if palette.visible:
		palette.update(_session.visible_agents(), _binder.seating, _binder.floors, _binder.stale)
	var next: Dictionary[String, Target] = {}
	pointer.targets.clear()
	if not _binder.stale:
		for station in _binder.stations:
			if station.key.is_empty():
				continue
			next[station.key] = _person(station, station.key, station.desk)
			var team := station.team.targets()
			for key in team:
				var id := key if key != "+N" else "+N:" + station.key
				next[id] = _person(station, id, team[key], key == "+N")
	_people = next
	_refresh_vacancies()
	_refresh_cards()
	if _board.visible:
		pointer.targets.append(_rows)
	if _lift_panel:
		pointer.targets.append(_lift_panel)
	pointer.targets.append(_panel)
	pointer.targets.append_array(_books)
	pointer.targets.append_array(_rests)
	_desk_focus.revalidate(pointer)
	if (_goal and not pointer.targets.has(_goal)) or (pointer.active and not pointer.targets.has(pointer.active)) \
		or (walk.seated and pointer.active and _session.desk_agent_key != pointer.active.key):
		_cancel()
		walk.stop()
	if pointer.current and not pointer.targets.has(pointer.current):
		pointer.select(null)
		_aim = null
		_tab_prompt = false
	notice.refresh_floor()


func _refresh_vacancies() -> void:
	var floor_number := _binder.current_floor
	var next: Dictionary[int, Target] = {}
	for number in range(1, _binder.stations.size() + 1):
		var room := _binder.vacancy(floor_number, number)
		if room.is_empty():
			continue
		var target: Target = _vacancies.get(number)
		var stamp := [floor_number, number, room]
		if target and target.identity == stamp:
			pointer.targets.append(target)
		else:
			var desk := _binder.stations[number - 1].desk
			target = _target("Hire agent", desk.to_global(VACANT_BOUNDS_CENTER), _desk_size(desk, VACANT_BOUNDS_SIZE), desk.to_global(Vector3.BACK * 1.5))
			target.tabbable = false
			target.identity = stamp
			target.desk = desk
			target.max_distance = DESK_MAX_DISTANCE
			target.highlight(desk, desk.get_node("nameplate") as Node3D)
		next[number] = target
	_vacancies = next
	hire.revalidate()
	dismiss.revalidate()


# Prepare the whole board before even a corner is in reach. The extra half
# metre on exit avoids rebuilding targets while pacing along the boundary.
func _update_board_view() -> void:
	var changed := false
	var eye := walk.eye.global_position
	for board in _binder.pr_boards.boards:
		var radius := CARD_MAX_DISTANCE + (1.8 if board.nearby else 1.3)
		var near := board == _focused_board or eye.distance_squared_to(board.face().origin) <= radius * radius
		if board.nearby != near:
			board.nearby = near
			changed = true
		if board.update_view(walk.eye, board == _focused_board):
			changed = true
	if changed:
		_refresh_cards()


# Each target covers its share of the board, so there are no gaps to aim into.
func _refresh_cards() -> void:
	for target in _page_targets:
		pointer.targets.erase(target)
	_page_targets.clear()
	for target: Target in _cards.values():
		pointer.targets.erase(target)
	var next: Dictionary[PrCard, Target] = {}
	for board in _binder.pr_boards.boards if _link_ready() else []:
		if not board.nearby:
			continue
		if board.pages > 1:
			# The felt sits behind every card, including the gaps on a short last page.
			_page_target(board, 0, "", Vector3.ZERO, Vector3(PrBoard.SIZE.x, PrBoard.SIZE.y, 0.01))
			for side: int in [-1, 1]:
				if board.page + side >= 0 and board.page + side < board.pages:
					var at := Vector3(PrBoard.BUTTON_X * side, PrBoard.FOOT, 0.035)
					_page_target(board, side, "Next page" if side > 0 else "Previous page", at, Vector3(0.26, 0.13, 0.035))
		for card: PrCard in board.cards.values():
			var target: Target = _cards.get(card)
			var stamp := [card.slot, card.data.number]
			if target and target.identity == stamp:
				pointer.targets.append(target)
			else:
				var share := Vector3(PrBoard.PITCH.x, PrBoard.PITCH.y, 0.04)
				target = _target("Pick up #%d" % card.data.number, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
				target.turn(board.face(), AABB(PrBoard.slot(card.slot) - share / 2, share))
				target.identity = stamp
				target.card = card
				target.board = board
				target.tabbable = false
				target.max_distance = CARD_MAX_DISTANCE
			next[card] = target
	_cards = next
	if _focused_board:
		if not _link_ready() or _binder.pr_boards.room_of(_focused_board).is_empty():
			_unfocus_pr_board()
		elif _focused_board.ordered.is_empty():
			_focused_slot = 0
			_board_page_edge = -999
		elif _board_page_edge != -999 and not _binder.pr_boards.awaiting_page(_focused_board):
			_focused_slot = 0 if _board_page_edge == 0 else _focused_board.ordered.size() - 1
			_board_page_edge = -999
		else:
			var selected: PrCard = _focused_board.cards.get(_focused_id)
			_focused_slot = _focused_board.ordered.find(selected) if selected else mini(_focused_slot, _focused_board.ordered.size() - 1)
	held.revalidate()


func _page_target(board: PrBoard, delta: int, label: String, at: Vector3, size: Vector3) -> void:
	var target := _target(label, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	target.turn(board.face(), AABB(at - size / 2, size))
	target.board = board
	target.tabbable = false
	target.max_distance = CARD_MAX_DISTANCE
	target.page_delta = delta
	_page_targets.append(target)


func _use_board(target: Target) -> void:
	if target.card:
		_pick_up(target)
	elif target.page_delta:
		_page(target.board as PrBoard, target.page_delta)


func _page(board: PrBoard, delta: int) -> void:
	if _binder.pr_boards.page_board(board, delta):
		if board == _focused_board:
			_board_page_edge = 0
		feedback.play("turn")


func _pick_up(target: Target) -> void:
	# A slot changes targets before the incoming face rotates into view.
	if not target.card.is_visible_in_tree():
		return
	var keep_board := _focused_board if target.board == _focused_board else null
	var keep_slot := _focused_slot
	lift.cancel_restore()
	feedback.play("lift")
	_cancel()
	walk.stop()
	_drag = false
	pointer.select(null)
	if keep_board:
		_focused_board = keep_board
		_focused_slot = keep_slot
	var id: String = (target.card as PrCard).data.id
	held.open(target.board as PrBoard, id)


func _on_card_stepped(card_id: String) -> void:
	if not _focused_board:
		return
	var card: PrCard = _focused_board.cards.get(card_id)
	if card:
		var index := _focused_board.ordered.find(card)
		if index >= 0:
			_focused_slot = index


func _pr_board_approach(board: PrBoard) -> Vector3:
	var point := board.to_global(Vector3(0, 0, 1.65))
	return Vector3(point.x, 0, point.z)


func _near_pr_board(board: PrBoard) -> bool:
	var local := board.face().affine_inverse() * walk.eye.global_position
	return local.z > 0.4 and walk.eye.global_position.distance_to(board.face().origin) <= CARD_MAX_DISTANCE


func _pick_pr_board() -> PrBoard:
	var boards := _binder.pr_boards.boards
	var room := _floor_plan.room_at(walk.body.global_position)
	if room >= 0 and room < boards.size() and not _binder.pr_boards.room_of(boards[room]).is_empty():
		return boards[room]
	var fallback: PrBoard
	for board in boards:
		if _binder.pr_boards.room_of(board).is_empty():
			continue
		if not board.ordered.is_empty():
			return board
		if not fallback:
			fallback = board
	return fallback


func _open_pr_board() -> void:
	if not _link_ready() or picker.visible or palette.visible or overview.visible or held.holding:
		return
	if _focused_board:
		_unfocus_pr_board()
		return
	var board := _pick_pr_board()
	if not board:
		if _session.link.host_state == "connected":
			feedback.caption("No pull requests on this floor")
		return
	if not walk.seated and not walk.resting and _near_pr_board(board) and board.reading_fov(walk.eye) <= walk.fov:
		_focus_pr_board(board)
		return
	lift.cancel_restore()
	feedback.play("click")
	_cancel()
	walk.stop()
	pointer.select(null)
	_pending_board_focus = board
	_fade.start(_session.reduced_motion)


func _focus_pr_board(board: PrBoard, jumped := false) -> void:
	_playing = true
	walk.stop()
	_focused_board = board
	_update_board_view()
	_board_page_edge = -999
	var target := _hit(Pointer.GamepadPointer.ray(walk.eye))
	if not jumped and target and target.board == board and target.card:
		var idx := board.ordered.find(target.card as PrCard)
		_focused_slot = idx if idx >= 0 else 0
	else:
		_focused_slot = 0
	if not board.ordered.is_empty():
		_focused_slot = clampi(_focused_slot, 0, board.ordered.size() - 1)
	_sync_cursor()


func _unfocus_pr_board() -> void:
	if not _focused_board:
		return
	_focused_board = null
	_focused_slot = 0
	_board_page_edge = -999
	_aim_card(null)


func _step_pr_board(delta: int) -> void:
	if not _focused_board or _focused_board.ordered.is_empty():
		return
	var count := _focused_board.ordered.size()
	var next := _focused_slot + delta
	if absi(delta) == PrBoard.COLUMNS:
		# Keep vertical moves in the same column across temporary gaps.
		var column := _focused_board.ordered[_focused_slot].slot % PrBoard.COLUMNS
		var step := signi(delta)
		for i in range(_focused_slot + step, count if step > 0 else -1, step):
			if _focused_board.ordered[i].slot % PrBoard.COLUMNS == column:
				next = i
				break
	if next >= count:
		if _binder.pr_boards.page_board(_focused_board, 1):
			_board_page_edge = 0
			feedback.play("turn")
			return
		next = posmod(next, count)
	elif next < 0:
		if _binder.pr_boards.page_board(_focused_board, -1):
			_board_page_edge = -1
			feedback.play("turn")
			return
		next = posmod(next, count)
	_focused_slot = next
	feedback.hover()


func _aim_card(card: PrCard) -> void:
	if is_instance_valid(_aimed) and _aimed != card:
		_aimed.aim(false, _session.reduced_motion)
	if card and _aimed != card:
		card.aim(true, _session.reduced_motion)
	_aimed = card


func _desk_size(desk: Node3D, local_size: Vector3) -> Vector3:
	return (desk.global_basis * local_size).abs()


func _person(station: Binder.Station, id: String, node: Node3D, badge := false) -> Target:
	var key := station.key if badge else id
	var stamp := _binder.identity(key)
	var desk := station.desk
	var target: Target = _people.get(id)
	var mini := node != desk
	var laptop := desk is Binder.Lounge
	var center := node.global_position if mini else desk.to_global(Vector3(0, 0.78, 0) if laptop else AGENT_BOUNDS_CENTER)
	if not target or target.identity != stamp:
		var size := Vector3(.15, .12, .07) if badge else Vector3(.18, .19, .16)
		if not mini:
			size = _desk_size(desk, Vector3(0.68, 0.86, 0.76) if laptop else AGENT_BOUNDS_SIZE)
		target = _target("", center, size, desk.to_global(Vector3.BACK * 1.5))
		target.key = key
		target.identity = stamp
		target.desk = desk
		if laptop:
			_target_approach(target)
		target.miniature = mini
		if mini:
			target.max_distance = DESK_MAX_DISTANCE
		target.highlight(node, null if mini else desk.get_node_or_null("nameplate") as Node3D)
	else:
		target.bounds.position = center - target.bounds.size / 2
		pointer.targets.append(target)
	var row: Dictionary = _session.mirror.agents[key]
	target.tabbable = not mini and not Board._helper(row)
	var number := _binder.stations.find(station)
	target.room = floori(number / float(Binder.Seating.ROOM))
	target.workspace = _binder.seating.room_project(_binder.current_floor, number + 1)
	target.action = Board.agent_label(row)
	if laptop and not mini:
		target.room = -1
		var status := "Reconnecting" if _binder.stale else Board.Team.new(row, [], {}).status.capitalize()
		target.action = Board.agent_label(row, _binder.stale) + " · " + status
	if badge:
		target.action = "Cycle helpers"
		target.cycle_team = station.team.cycle
	return target


# A startup laptop may be registered before the navigation mesh is ready.
# Resolve against the live map again when the player actually visits it.
func _target_approach(target: Target) -> Vector3:
	if target.desk is Binder.Lounge:
		var approach := (target.desk as Binder.Lounge).approach
		var map := walk.get_navigation_map()
		if NavigationServer3D.map_get_iteration_id(map) > 0:
			approach = NavigationServer3D.map_get_closest_point(map, approach)
		target.approach = approach
	return target.approach


func _bind_approach(target: Target) -> void:
	target.activated.connect(_activate)
	target.hovered.connect(feedback.hover)


func _target(action: String, center: Vector3, size: Vector3, approach: Vector3) -> Target:
	var target := Target.new(center, size)
	target.action = action
	target.approach = approach
	_bind_approach(target)
	pointer.targets.append(target)
	return target


func _apply() -> void:
	walk.fov = _prefs.number("fov")
	_prefs.mix(walk.duck_db)
	if _card.visible:
		_playing = true


func _on_settings_visibility_changed() -> void:
	# Settings pause routes, but discard manual momentum.
	if _card.visible:
		_close_overview()
	if _card.visible and not walk.moving:
		_interrupt_visit()
		walk.stop()
	if _card.visible:
		palette.close()
		held.close()
		viewer.close()
	_sync_cursor()


func _on_input_focus_changed(_active: bool) -> void:
	_sync_cursor()


func _exit_tree() -> void:
	if is_instance_valid(_card):
		if _card.visibility_changed.is_connected(_ride.hide):
			_card.visibility_changed.disconnect(_ride.hide)
		if _card.visibility_changed.is_connected(_on_settings_visibility_changed):
			_card.visibility_changed.disconnect(_on_settings_visibility_changed)
		if _card.visibility_changed.is_connected(terminal.close):
			_card.visibility_changed.disconnect(terminal.close)
	if _session:
		if _session.link.state_changed.is_connected(_interrupt_visit):
			_session.link.state_changed.disconnect(_interrupt_visit)
		if _session.input_focus_changed.is_connected(_on_input_focus_changed):
			_session.input_focus_changed.disconnect(_on_input_focus_changed)
	if _prefs:
		if _prefs.changed.is_connected(_interrupt_visit):
			_prefs.changed.disconnect(_interrupt_visit)
		if _prefs.changed.is_connected(_apply):
			_prefs.changed.disconnect(_apply)
	if is_instance_valid(_board):
		if _board.chosen.is_connected(_jump_to):
			_board.chosen.disconnect(_jump_to)
		if _board.hovered.is_connected(feedback.hover):
			_board.hovered.disconnect(feedback.hover)
		if _board.paged.is_connected(_on_board_paged):
			_board.paged.disconnect(_on_board_paged)
		_board.accepts_input = Callable()
		_board.set_focused(false)
	Occlusion.clear(_floor_plan)
	_motion_blur.reset()
	_desk_focus.clear()
	overview.close()
	pointer.select(null)
	if _captured:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_captured = false
	if walk.body:
		walk.leave()
		walk.eye.transform = Transform3D(Basis.IDENTITY, walk.STAND)
		walk.eye.fov = 75


func _physics_process(_delta: float) -> void:
	pass


# Drive navigation and camera motion at render cadence for tear-free high-Hz
# motion while honoring tests that pause input via set_physics_process(false).
func _process(delta: float) -> void:
	if is_physics_processing():
		advance(delta)


func advance(delta: float) -> void:
	if rig:
		if not lift.done:
			lift.advance(delta)
			if lift.done:
				_announce_floor()
		xr_frame.emit(delta)
		return
	if not lift.done:
		_motion_blur.reset()
		lift.advance(delta)
		if lift.done:
			_announce_floor()
			_sync_cursor()
		return
	if _ride.visible:
		_motion_blur.reset()
		_ride.advance(delta)
		_sync_cursor()
		return
	if overview.visible:
		overview.advance(delta)
	if _fade.visible:
		_motion_blur.reset()
		_fade.advance(delta)
		_sync_cursor()
		return
	if not _live_view():
		if walk.moving:
			walk.stop_look()
		else:
			walk.stop()
		_motion_blur.reset()
		_update_focus(delta, null)
		indicator.refresh(false)
		return
	if walk.seated:
		walk.stop_look()
		_motion_blur.reset()
		walk.step(delta, Vector2.ZERO)
		_update_focus(delta, null)
		indicator.refresh(false)
		return
	var stick := Input.get_vector("left", "right", "forward", "back")
	var look := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	# Modifier chords such as Ctrl+Shift+Left/Right must never pan the camera.
	if Input.is_key_pressed(KEY_CTRL) and Input.is_key_pressed(KEY_SHIFT):
		look = Vector2.ZERO
	if pointer.active == _rows or _focused_board:
		look = Vector2.ZERO
	if stick != Vector2.ZERO:
		lift.cancel_restore()
		if walk.resting:
			stick = Vector2.ZERO # A tap stands; hold to keep walking.
		_cancel()
		pointer.select(null)
	if look != Vector2.ZERO:
		_begin_manual_look()
	walk.step_look(delta, look, _session.reduced_motion)
	var look_point := Vector3.ZERO
	var has_look_point := false
	if _focused_board and not walk.seated:
		look_point = _focused_board.face().origin
		has_look_point = true
	elif _aim and not walk.seated:
		look_point = _aim.bounds.get_center()
		has_look_point = true
	if has_look_point:
		var offset := look_point - walk.eye.global_position
		var yaw := atan2(-offset.x, -offset.z)
		var pitch := atan2(offset.y, Vector2(offset.x, offset.z).length())
		var amount := 1.0 if _session.reduced_motion else 1 - exp(-6 * delta)
		var eye := walk.eye
		eye.rotation.y = lerp_angle(eye.rotation.y, yaw, amount)
		eye.rotation.x = lerpf(eye.rotation.x, pitch, amount)
	walk.step(delta, stick, Input.is_key_pressed(KEY_SHIFT))
	if _playing and walk.standing:
		var normal := walk.fov + SPRINT_FOV * walk.sprint_fov_blend
		var lens := minf(normal, _focused_board.reading_fov(walk.eye)) if _focused_board else normal
		if _session.reduced_motion:
			walk.eye.fov = minf(lens, walk.fov)
		elif _focused_board or walk.eye.fov < walk.fov:
			var eased := lerpf(walk.eye.fov, lens, 1 - exp(-10 * delta))
			walk.eye.fov = lens if absf(lens - eased) < 0.02 else eased
		else:
			walk.eye.fov = move_toward(walk.eye.fov, lens, 30 * delta)
	_motion_blur.advance(delta, _session.graphics.motion_blur,
		not _session.reduced_motion and walk.standing and not pointer.active)
	_sync_cursor(delta)


func _begin_manual_look() -> void:
	_playing = true
	_aim = null
	_tab_prompt = false
	if not pointer.active:
		pointer.select(null)


func _look(amount: Vector2) -> void:
	_begin_manual_look()
	walk.look(amount)


func _cancel() -> void:
	_ride.hide()
	# Before cover the camera still shows the outgoing desk. Only discard
	# a destination lens when cancelling the reveal.
	if _fade.visible and not _visit_pending():
		_desk_focus.clear()
	_fade.hide()
	_jump_key = ""
	_jump_stamp = []
	_pending_hop = []
	_playing = true
	_aim = null
	_tab_prompt = false
	_goal = null
	_pending_board_focus = null
	_unfocus_pr_board()
	pointer.focus(null)
	if walk.seated:
		terminal.fold_seated(_session.reduced_motion)
	walk.leave()


func _go(point: Vector3, target: Target = null) -> void:
	if rig:
		return
	lift.cancel_restore()
	_cancel()
	if not walk.go(point):
		feedback.caption("No clear path")
		if target:
			pointer.select(null)
		return
	_goal = target
	_aim = target


# Only the board knows where its individual flaps and page buttons are.
# Keyboard activation and traversal already run through the desktop actions.
func _board_input(event: InputEvent) -> bool:
	var wheel := event is InputEventMouseButton and (event as InputEventMouseButton).button_index in [
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]
	return _live_view() and pointer.active == _rows and (
		event.is_action("point") or event is InputEventMouseMotion or wheel
		or event.is_action("ui_page_up") or event.is_action("ui_page_down"))


func _on_board_paged() -> void:
	feedback.play("click")


func _activate() -> void:
	var rest := pointer.current as _RestSeat
	if rest and (not walk.standing or not rest.available()):
		pointer.select(null)
		return
	if pointer.active == _rows and pointer.current == _rows:
		_board.activate()
		return
	feedback.play("click")
	if pointer.current.cycle_team.is_valid():
		pointer.current.cycle_team.call()
		_refresh()
		return
	_go(_target_approach(pointer.current), pointer.current)
	if rest:
		pointer.select(null)


func _visit_pending() -> bool:
	return (_fade.visible or rig != null) and (_goal or not _jump_key.is_empty() or _pending_board_focus != null)


func _interrupt_visit() -> void:
	if _visit_pending():
		_cancel()


func _jump_agent_stamp(key: String) -> Array:
	var place := _binder.seating.location(key)
	if _binder.stale or place.x < 1 or not _session.mirror.agents.has(key):
		return []
	var row: Dictionary = _session.mirror.agents[key]
	if _session.is_agent_hidden(row):
		return []
	var target: Dictionary = row.target if row.get("target") is Dictionary else {}
	return [place, row.get("machineId"), row.get("workspaceId"), row.get("paneId"),
		row.get("terminalId"), row.get("agentKind"), target.get("binding"), row.get("parentKey"), row.get("helper", false)]


func _link_ready() -> bool:
	var link := _session.link
	return link.state == SessionState.Link.State.READY and link.host_state in ["", "connected"] \
		and not _session.mirror.needs_snapshot and not _binder.stale


func _clear_hop_tour() -> void:
	_last_hop_key = ""
	_hop_origin = ""
	_hop_last = ""
	_hop_progress = 0


func _live_leads() -> Array[_HopLead]:
	var leads: Array[_HopLead] = []
	for floor_number in range(1, _binder.seating.floor_count + 1):
		for desk_number in range(1, _binder.stations.size() + 1):
			var key := _binder.seating.occupant(floor_number, desk_number)
			if key.is_empty():
				continue
			var row: Dictionary = _session.mirror.agents.get(key, {})
			if _session.is_agent_hidden(row) or not LeadUpdates.lead(row):
				continue
			leads.append(_HopLead.new(key, floor_number,
				floori((desk_number - 1) / float(Binder.Seating.ROOM)),
				_binder.seating.room_project(floor_number, desk_number)))
	return leads


func _hop_index(leads: Array[_HopLead], key: String) -> int:
	if key.is_empty():
		return -1
	for i in leads.size():
		if leads[i].key == key:
			return i
	return -1


# Finishes the origin's room, its workspace's other rooms on that floor,
# the rest of that floor, then the remaining floors in floor and desk order.
func _hop_tour(leads: Array[_HopLead], origin_index: int, heading: int) -> Array[_HopLead]:
	var origin := leads[origin_index]
	var home: Array[_HopLead] = []
	var kin: Array[_HopLead] = []
	var floor_rest: Array[_HopLead] = []
	var other_floors: Array[_HopLead] = []
	for i in leads.size():
		var lead := leads[(origin_index + i) % leads.size()]
		if lead.floor_number != origin.floor_number:
			other_floors.append(lead)
		elif lead.room == origin.room:
			home.append(lead)
		elif not origin.workspace.is_empty() and lead.workspace == origin.workspace:
			kin.append(lead)
		else:
			floor_rest.append(lead)
	if heading > 0:
		home.append_array(kin)
		home.append_array(floor_rest)
		home.append_array(other_floors)
		return home
	home.append(home.pop_front())
	home.append_array(other_floors)
	home.append_array(floor_rest)
	home.append_array(kin)
	return home


func _hop_start(leads: Array[_HopLead], step: int, room: int) -> String:
	var floor_leads: Array[_HopLead] = []
	for lead in leads:
		if lead.floor_number == _binder.current_floor:
			floor_leads.append(lead)
	if not floor_leads.is_empty():
		var near: Array[_HopLead] = []
		if room != -1:
			for lead in floor_leads:
				if lead.room == room:
					near.append(lead)
		if near.is_empty():
			near = floor_leads
		if step < 0:
			return near[-1].key
		var targets: Array[Target] = []
		for lead in near:
			var target: Target = _people.get(lead.key)
			if target and target.tabbable:
				targets.append(target)
		return pointer.cycle_start(eye, targets).key if not targets.is_empty() else near[0].key
	if step > 0:
		for lead in leads:
			if lead.floor_number > _binder.current_floor:
				return lead.key
		return leads[0].key
	for i in range(leads.size() - 1, -1, -1):
		if leads[i].floor_number < _binder.current_floor:
			return leads[i].key
	return leads[-1].key


func _hop_lead(step: int) -> void:
	if not _link_ready():
		return
	var leads := _live_leads()
	if leads.is_empty():
		if _session.link.host_state == "connected":
			feedback.caption("No live agents")
		return
	var room := _floor_plan.room_at(_feet())
	# The studio walls are glass. Neither a lead seen in another room nor the one
	# last visited there counts once you stand in this one.
	var anchor_key := ""
	for lead: Target in [_people.get(_last_hop_key), _hit(Pointer.GamepadPointer.ray(eye))]:
		if lead and lead.tabbable and _hop_index(leads, lead.key) != -1 and (room == -1 or lead.room == room):
			anchor_key = lead.key
	var origin := _hop_origin
	var heading := _hop_heading
	var progress := _hop_progress
	var next_key := ""
	if not anchor_key.is_empty():
		var origin_index := _hop_index(leads, origin)
		if anchor_key != _hop_last or origin_index == -1 or (progress == 0 and anchor_key == origin and step != heading):
			origin = anchor_key
			heading = step
			progress = 0
			origin_index = _hop_index(leads, origin)
		var order := _hop_tour(leads, origin_index, heading)
		var anchor_index := _hop_index(order, anchor_key)
		next_key = order[posmod(anchor_index + step, order.size())].key
		progress = progress + 1 if step == heading else maxi(0, progress - 1)
	else:
		next_key = _hop_start(leads, step, room)
		origin = next_key
		heading = step
		progress = 0
	var local_target: Target = _people.get(next_key)
	if leads.size() == 1 and local_target and _feet().distance_to(_target_approach(local_target)) < 0.25:
		return
	_jump_to(next_key, null, true, [origin, next_key, heading, progress])


func _push_history(stack: Array[String], key: String) -> void:
	if key.is_empty():
		return
	if stack.is_empty() or stack[-1] != key:
		stack.append(key)
		if stack.size() > MAX_JUMP_HISTORY:
			stack.pop_front()


func _jump_history(forward: bool) -> void:
	if not _link_ready():
		return
	var source := _forward_history if forward else _back_history
	var opposite := _back_history if forward else _forward_history
	var current := _current_agent_key()
	while not source.is_empty():
		var candidate: String = source.pop_back()
		if candidate.is_empty() or candidate == current:
			continue
		if walk.seated and _session.focused_agent_key == candidate:
			continue
		if _jump_agent_stamp(candidate).is_empty():
			continue
		_push_history(opposite, current)
		_jump_to(candidate, null, false)
		return
	if _session.link.host_state == "connected":
		feedback.caption("No next agent" if forward else "No previous agent")


func _record_jump(key: String, origin: String) -> void:
	if not origin.is_empty() and origin != key:
		_push_history(_back_history, origin)
		_forward_history.clear()
	notice.mark_jumped(key)


func _jump_to(key: String, tab_target: Target = null, record_history := true, hop: Array = []) -> void:
	if rig and (not rig.input_active or not xr_cover.is_valid() or not xr_place.is_valid() or _visit_pending()):
		return
	if key.is_empty() or not lift.done or _ride.visible or _fade.visible or _card.visible or hire.visible or dismiss.visible or viewer.visible or notes.visible or held.holding or picker.visible:
		return
	if not _link_ready():
		return
	if walk.seated and _session.focused_agent_key == key:
		return
	if _jump_agent_stamp(key).is_empty():
		return
	_jump_from = _current_agent_key() if record_history else ""
	if not rig:
		_record_jump(key, _jump_from)
	lift.cancel_restore()
	feedback.play("click")
	_cancel()
	walk.stop()
	pointer.select(null)
	# Keep the selected agent's prompt until the fade covers the jump.
	_aim = tab_target
	_tab_prompt = tab_target != null
	_jump_key = key
	# Leaving the last desk may just have packed this one onto another floor.
	_jump_stamp = _jump_agent_stamp(key)
	_pending_hop = hop
	if rig:
		xr_cover.call()
	else:
		_fade.start(_session.reduced_motion)


func _can_visit(target: Target) -> bool:
	if not target or not pointer.targets.has(target):
		return false
	if target.key.is_empty():
		return target != _rows or _board.visible
	var link := _session.link
	return link.state == SessionState.Link.State.READY and link.host_state in ["", "connected"] \
		and not _session.mirror.needs_snapshot and not target.identity.is_empty() \
		and target.identity == _binder.identity(target.key)


func _visit() -> void:
	if rig and (not rig.input_active or not xr_place.is_valid() or _pending_board_focus or _jump_key.is_empty()):
		_cancel()
		return
	# Hand the camera back to the player under cover.
	overview.close()
	if _pending_board_focus:
		var board := _pending_board_focus
		_pending_board_focus = null
		if not _link_ready() or _binder.pr_boards.room_of(board).is_empty() \
			or not walk.approach(_pr_board_approach(board), board.face().origin):
			_cancel()
			return
		_focus_pr_board(board, true)
		return
	if not _jump_key.is_empty():
		var key := _jump_key
		var stamp := _jump_stamp
		var hop := _pending_hop
		_jump_key = ""
		_jump_stamp = []
		_pending_hop = []
		_aim = null
		_tab_prompt = false
		var link := _session.link
		var place := _binder.seating.location(key)
		if link.state != SessionState.Link.State.READY or link.host_state not in ["", "connected"] \
			or _session.mirror.needs_snapshot or _binder.stale or _jump_agent_stamp(key) != stamp:
			_cancel()
			pointer.select(null)
			return
		if place.x != _binder.current_floor:
			_binder.travel(place.x)
			if _binder.current_floor != place.x:
				_cancel()
				pointer.select(null)
				return
			if not rig:
				_announce_floor()
				if audio:
					audio.lift_opened()
		var target: Target = _people.get(key)
		if not _can_visit(target):
			_cancel()
			return
		var approach := _target_approach(target)
		var placed: bool = xr_place.call(target, approach) if rig else walk.approach(approach, target.bounds.get_center())
		if not placed:
			_cancel()
			return
		if rig:
			xr_landed = _finish_visit.bind(key, hop, stamp)
		else:
			_finish_visit(key, hop, stamp)
		return
	# Recheck both the occupant (including a helper's parent) and the path
	# before moving the body. Arrival can request terminal control.
	if _goal != pointer.current or not _can_visit(_goal) or not walk.visit(_target_approach(_goal), _goal.bounds.get_center()):
		_cancel()
		pointer.select(null)


func _finish_visit(key: String, hop: Array, stamp: Array) -> void:
	if rig:
		var target: Target = _people.get(key)
		if not _link_ready() or _jump_agent_stamp(key) != stamp or not _can_visit(target):
			return
		_record_jump(key, _jump_from)
	_last_hop_key = key
	_hop_floor = _binder.current_floor
	if hop.size() == 4:
		_hop_origin = hop[0]
		_hop_last = hop[1]
		_hop_heading = hop[2]
		_hop_progress = hop[3]
	else:
		_hop_origin = ""
		_hop_last = ""
		_hop_progress = 0
	_acknowledge_lead(key)


func _acknowledge_lead(key: String) -> void:
	_binder.share_seen(key)
	notice.mark_visited(key, true)


func _arrived() -> void:
	if rig or not _goal:
		return
	var target := _goal
	_goal = null
	var rest := target as _RestSeat
	if rest:
		_aim = null
		if rest.available():
			walk.rest(rest.approach, rest.view)
		return
	if target.desk and target.key.is_empty():
		_aim = null
		_tab_prompt = false
		_clear_hop_tour()
		pointer.select(null)
		breaks.vacancy(target.identity)
		return
	if target.desk and target.identity != _binder.identity(target.key):
		_cancel()
		pointer.select(null)
		return
	pointer.select(target)
	_aim = _rows if target == _rows else null
	_tab_prompt = false
	if target == _panel:
		_card.show()
		return
	pointer.focus(target)
	if _lift_panel and target == _lift_panel:
		picker.open(_binder.current_floor, _binder.floors, _session.reduced_motion)
	elif target.desk:
		_seat = target.desk.get_node("focus_camera") as Camera3D
		walk.sit(_seat, target.key)
		if _session.focused_agent_key == target.key:
			terminal.open_seated(_session.reduced_motion)
			terminal.begin()
		else:
			_cancel()


func _mouse_ray(event: InputEventMouseButton) -> Vector3:
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return Pointer.GamepadPointer.ray(walk.eye)
	return Pointer.MousePointer.ray(walk.eye, event.position)


func _hit(ray: Vector3) -> Target:
	var target := pointer.hit(eye.global_position, ray)
	if target and target.board and _behind_desk(target, ray):
		return null
	return null if target == _rows and not _board.visible else target


# Only occupied and vacant desks are targets. Any other desk hides a card too.
func _behind_desk(target: Target, ray: Vector3) -> bool:
	var origin := eye.global_position
	var card: Vector3 = target.contact(origin, ray)
	for station in _binder.stations:
		if station.desk is Binder.Lounge:
			continue
		var local := station.desk.global_transform.affine_inverse()
		if _desk_focus.WORK_AREA.intersects_segment(local * origin, local * card) != null:
			return true
	return false


# Tab can select a lead agent beyond its draw distance or behind a partition.
# Starting the walk or looking manually hands the reticle back to gaze.
func _tab_selected() -> bool:
	return _aim != null and not walk.moving


func _action_target() -> Target:
	return _aim if _tab_selected() else _hit(Pointer.GamepadPointer.ray(walk.eye))


func _dismissible_target(target: Target) -> bool:
	return target != null and not target.key.is_empty() and not target.miniature \
		and not target.cycle_team.is_valid() and dismiss.can_dismiss(target.key)


func _open_dismiss_seated() -> void:
	if walk.seated and not _session.desk_agent_key.is_empty():
		dismiss.open(_session.desk_agent_key)


func _open_file(path: String, line: int) -> void:
	# Held keys and the link's hand cursor stay behind with the terminal.
	terminal.clear_input()
	viewer.open(_session.focused_agent_key, path, line)


func _on_dismissed(agent_key: String) -> void:
	if walk.seated and (_session.desk_agent_key == agent_key or _session.focused_agent_key == agent_key):
		_cancel()
		walk.stop()


func _office_visible() -> bool:
	return _session.has_input_focus and lift.done and not _ride.visible and not _card.visible and not overview.visible


func _world_view() -> bool:
	return not rig and _office_visible()


func _live_view() -> bool:
	return not rig and office_active()


func office_active() -> bool:
	return _office_visible() and not breaks.visible and not hire.visible and not dismiss.visible and not viewer.visible and not notes.visible and not held.holding \
		and not picker.visible and not palette.visible


func _roaming() -> bool:
	return _live_view() and walk.standing and not pointer.active


func _update_focus(delta: float, target: Target, covered := false) -> void:
	if walk.resting or _session.graphics.preset != "ultra" or _session.reduced_motion or not _world_view() or not _desk_focus.sync_camera():
		_desk_focus.clear()
		return
	if not _live_view():
		_desk_focus.pause(delta)
		return
	if delta <= 0 or (_fade.visible and not covered):
		return
	if walk.seated:
		target = _people.get(_session.desk_agent_key)
		_desk_focus.advance(delta, target, true)
		return
	var ray := Pointer.GamepadPointer.ray(walk.eye)
	# Compare floor headings so a diagonal pass stays clear even when looking
	# level, and looking down doesn't disqualify a straight approach.
	var heading := Vector3(ray.x, 0, ray.z).normalized()
	var visiting := walk.moving and _goal and target and target.desk == _goal.desk
	if not visiting and walk.velocity.dot(heading) < 0.8 * walk.velocity.length():
		_desk_focus.retreat(delta)
		return
	if not walk.standing or (target and _tab_selected()):
		# Tab and the return from a seat bypass the cursor ray.
		target = _hit(ray)
	_desk_focus.advance(delta, _desk_focus.across_desk(pointer, ray, target), false)


func _voice_key(target: Target) -> String:
	return target.key if target and not target.cycle_team.is_valid() else ""


# Only advance() passes elapsed time, so input events never count as dwell.
func _sync_cursor(dwell := 0.0) -> void:
	if rig:
		return
	if not is_inside_tree():
		return
	_update_board_view()
	var roam := _roaming()
	gaze_voice.update(roam and not _fade.visible, feedback.caption_space())
	# Embedded views have their own pointer, never lock the host window.
	var resting := walk.resting and _live_view()
	var capture := (roam or resting) and get_viewport() == get_window() and get_window().has_focus()
	if capture != _captured:
		_captured = capture
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if capture else Input.MOUSE_MODE_VISIBLE
	# Gaze is not a Tab selection. Only explicit selection plays hover cues.
	var target := _action_target() if roam else null
	_update_focus(dwell, target)
	# Reset dwell at the desk so stepping back starts a fresh wait.
	var approaching_lead := walk.moving and target and target.tabbable and target == _goal
	var close_lead := target and target.tabbable and target.desk \
		and walk.body.global_position.distance_to(target.desk.global_position) <= LEAD_GAZE_MIN_DISTANCE
	var laptop := target and target.tabbable and target.desk is Binder.Lounge
	var gaze := target if not _fade.visible and not approaching_lead and (not close_lead or laptop) else null
	if gaze and gaze.card and not gaze.card.visible:
		gaze = null
	if gaze and gaze == _gaze_target:
		_gaze_dwell += dwell
	else:
		_gaze_dwell = 0.0
	_gaze_target = gaze
	if roam and _focused_board:
		var focused_card := _focused_board.card_at(_focused_slot)
		var label := ""
		if focused_card and focused_card.visible:
			label = "Pick up #%d   ·   Arrows select   ·   Esc exits" % focused_card.data.number
		feedback.aim(roam, label, true)
		_aim_card(focused_card)
		indicator.refresh(roam and not _fade.visible and not picker.visible)
		return
	var required := LEAD_GAZE_DWELL_SECONDS if target and target.tabbable else GAZE_DWELL_SECONDS
	var shown := target and ((target == _aim and _tab_prompt) or _gaze_dwell >= required)
	var action := target.action if shown else ""
	if shown and laptop and not close_lead:
		action += "   ·   Laptop   ·   Alt+D  Call back"
	if resting:
		feedback.aim(true, "Stand", true)
	else:
		feedback.aim(roam, action, shown and (target.board != null or (laptop and close_lead)))
	_aim_card(target.card as PrCard if target and target.card else null)
	indicator.refresh(roam and not _fade.visible and not picker.visible)


func _notification(what: int) -> void:
	if what not in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT]:
		return
	_desk_focus.clear()
	_drag = false
	_close_overview()
	if palette.visible:
		palette.close()
	if breaks.visible:
		breaks.close()
	if walk.seated:
		if picker.visible:
			picker.close()
	elif picker.visible or walk.moving or _fade.visible or _ride.visible:
		picker.close()
		_cancel()
	walk.stop()
	# Embedded option menus take window focus while the app stays active.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if hire.visible:
			hire.close()
		if dismiss.visible:
			dismiss.close()
		viewer.close()


func _input(event: InputEvent) -> void:
	if rig:
		return
	if not _session.has_input_focus:
		get_viewport().set_input_as_handled()
		return
	if breaks.visible:
		if not event is InputEventMouse:
			breaks.handle(event)
			get_viewport().set_input_as_handled()
		return
	if _card.visible or hire.visible or dismiss.visible or viewer.visible or held.holding:
		_drag = false
		return
	if _handle(event):
		get_viewport().set_input_as_handled()
		# Mouse motion can arrive at 1-8 kHz; advance() syncs gaze once per frame.
		if not (event is InputEventMouseMotion):
			_sync_cursor()


func _handle(event: InputEvent) -> bool:
	if notes.visible:
		return notes.handle(event)
	var back := event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out")
	var settings := event.is_action_pressed("settings")
	if _ride.visible:
		if back or settings:
			_cancel()
			if settings:
				_card.show()
		return true
	# Keep ownership through both flights, including the cancellable part
	# of a desk dive. No motion, click or chord reaches a seated terminal.
	if overview.visible:
		if settings:
			_card.show()
		elif _fade.visible:
			if back or event.is_action_pressed("overview_menu", false, true):
				_cancel()
				_close_overview(false)
		else:
			overview.handle(event)
		return true
	# A grant may already be live while the destination is still obscured.
	if _fade.visible and not (back or settings):
		return true
	if picker.handle(event):
		return true
	if palette.visible:
		return palette.handle(event)
	if lift.done and notice.handle(event, Input.mouse_mode != Input.MOUSE_MODE_CAPTURED, _session.focused_agent_key):
		return true
	if lift.done and event.is_action_pressed("next_alert", true, true):
		if not event.is_echo():
			var key := notice.next_target(_session.focused_agent_key)
			if not key.is_empty():
				_jump_to(key)
			elif _link_ready() and _session.link.host_state == "connected" and not notice.has_pending_alert(_session.focused_agent_key):
				feedback.caption("No other alerts" if notice.waiting_count() > 0 else "All caught up")
		return true
	if lift.done and (event.is_action_pressed("jump_back", true, true) or event.is_action_pressed("jump_forward", true, true)):
		var forward := event.is_action_pressed("jump_forward", true, true)
		Input.action_release("look_right" if forward else "look_left")
		if not event.is_echo():
			_jump_history(forward)
		return true
	if lift.done and event.is_action_pressed("floors_menu", true, true):
		if not event.is_echo():
			_open_floors()
		return true
	if lift.done and event.is_action_pressed("agents_menu", true, true):
		if not event.is_echo():
			_open_agents()
		return true
	if lift.done and event.is_action_pressed("overview_menu", true, true):
		if not event.is_echo():
			_open_overview()
		return true
	var browse := _roaming() and event.is_action_pressed("all_notes", true, true)
	if lift.done and (browse or event.is_action_pressed("notes_menu", true, true)):
		if not event.is_echo():
			var room := _floor_plan.room_at(walk.body.global_position)
			if walk.seated:
				var slot := _binder.seating.location(_session.desk_agent_key).y
				room = floori((slot - 1) / float(Binder.Seating.ROOM))
			elif _focused_board:
				room = _binder.pr_boards.boards.find(_focused_board)
			elif room < 0 and not browse:
				# The corner notebook can be read from the aisle outside its room.
				var target := _action_target()
				if target and target in _books:
					room = target.room
			_open_notes(room, browse)
		return true
	if lift.done and event.is_action_pressed("prs_board", true, true):
		if not event.is_echo():
			_open_pr_board()
		return true
	if walk.resting and not settings and not event is InputEventMouseMotion:
		if back or event.is_action_pressed("interact") or event.is_action_pressed("activate") \
				or event.is_action_pressed("stand_up", false, true) or event.is_action_pressed("point"):
			_cancel()
			return true
		# Block desk traversal, but leave unrelated shortcuts to the world host.
		return event.is_action("next_target") or event.is_action("previous_target") or event.is_action("ui_accept")
	if event is InputEventKey and lift.done and not _fade.visible:
		var chord := event as InputEventKey
		if chord.keycode == KEY_D and chord.get_modifiers_mask() == KEY_MASK_ALT:
			Input.action_release("right")
			if chord.pressed and not chord.echo:
				var target := _action_target() if _roaming() else null
				if walk.seated:
					breaks.toggle(_session.desk_agent_key, false)
				elif target and target.tabbable and target.desk:
					breaks.toggle(target.key, false)
				elif _people.has(_outbound) and _binder.identity(_outbound) == _outbound_identity:
					var slot := _binder.seating.location(_outbound).y
					if slot > Binder.Seating.DESKS and _binder.stations[slot - 1].trip:
						breaks.toggle(_outbound, false)
			return true
	if walk.seated and not _fade.visible and terminal.handle(event):
		return true
	if event is InputEventKey and _roaming() and not _fade.visible:
		var key := event as InputEventKey
		var talking := key.is_action_pressed("talk", true, true)
		var replaying := key.is_action_pressed("replay", true, true)
		var broadcasting: bool = key.pressed and gaze_voice.is_broadcast_key(key)
		if talking or replaying or broadcasting or (key.keycode == KEY_ESCAPE and key.pressed):
			var gazed := _hit(Pointer.GamepadPointer.ray(walk.eye)) if (talking or replaying) else null
			var room := _floor_plan.room_at(walk.body.global_position) if broadcasting else -1
			if gaze_voice.handle(key, _voice_key(gazed), room):
				return true
	if back or settings:
		if _focused_board and not settings:
			_unfocus_pr_board()
		elif settings or (not pointer.active and not walk.moving and not _fade.visible):
			_card.show()
		else:
			_cancel()
			walk.stop()
		return true
	if not lift.done:
		return true
	if event.is_action("drag"):
		if walk.seated:
			_drag = false
			return true
		_drag = event.is_pressed()
		if _drag:
			_turned = false
		return true
	if walk.seated:
		return true
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and k.keycode == KEY_TAB and k.ctrl_pressed and not k.alt_pressed and not k.meta_pressed:
			if not k.is_echo() and walk.standing and not pointer.active:
				_hop_lead(-1 if k.shift_pressed else 1)
			return true
		if k.is_action_pressed("dismiss", false, true) \
			and walk.standing and not pointer.active:
			var target := _action_target()
			if _dismissible_target(target):
				_cancel()
				walk.stop()
				dismiss.open(target.key)
				return true
	if _focused_board and walk.standing and not pointer.active:
		if event.is_action_pressed("ui_right", true):
			_step_pr_board(1)
			return true
		if event.is_action_pressed("ui_left", true):
			_step_pr_board(-1)
			return true
		if event.is_action_pressed("ui_down", true):
			_step_pr_board(PrBoard.COLUMNS)
			return true
		if event.is_action_pressed("ui_up", true):
			_step_pr_board(-PrBoard.COLUMNS)
			return true
		if event.is_action_pressed("next_target") or event.is_action_pressed("previous_target"):
			var reverse := event.is_action_pressed("previous_target") or (event is InputEventKey and (event as InputEventKey).shift_pressed)
			_step_pr_board(-1 if reverse else 1)
			return true
		if event.is_action_pressed("activate") or event.is_action_pressed("interact"):
			var card := _focused_board.card_at(_focused_slot)
			if card:
				var target: Target = _cards.get(card)
				if target:
					_pick_up(target)
			return true
		if event is InputEventMouseMotion:
			return true
	if walk.standing and not pointer.active:
		var wheel := event as InputEventMouseButton
		var delta := int(event.is_action_pressed("ui_page_down", true)) - int(event.is_action_pressed("ui_page_up", true))
		if wheel and wheel.pressed and wheel.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			delta = 1 if wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1
		if delta:
			var target := _hit(_mouse_ray(wheel)) if wheel else _action_target()
			var board := _focused_board if _focused_board else (target.board as PrBoard if target else null)
			if board:
				_page(board, delta)
				return true
	if event is InputEventMouseMotion:
		if pointer.active == _rows:
			return false
		var relative := (event as InputEventMouseMotion).screen_relative
		if (walk.standing or walk.resting) and not pointer.active and relative != Vector2.ZERO:
			_turned = true
			if _prefs.enabled("invert_y"):
				relative.y *= -1
			_look(relative * _prefs.number("sensitivity") * 0.000025)
		return true
	if event.is_action_pressed("next_target") or event.is_action_pressed("previous_target"):
		_cancel()
		walk.stop()
		var reverse := event.is_action_pressed("previous_target") or (event is InputEventKey and (event as InputEventKey).shift_pressed)
		pointer.room = _floor_plan.room_at(walk.body.global_position)
		pointer.cycle(-1 if reverse else 1, walk.eye)
		_aim = pointer.current
		_tab_prompt = _aim != null
		return true
	var activate := event.is_action_pressed("activate")
	var interact := event.is_action_pressed("interact")
	if activate or interact:
		if pointer.active:
			if activate or (interact and pointer.active == _rows):
				pointer.activate()
		elif walk.standing or _aim:
			var target := _action_target()
			if target and target.board:
				_use_board(target)
			elif interact and _tab_selected() and target.desk and not target.key.is_empty():
				_jump_to(target.key, target)
			elif interact and target and not target.cycle_team.is_valid() \
				and (not target.identity.is_empty() or target in [_rows, _panel, _lift_panel]):
				_fade_to(target)
			else:
				pointer.select(target)
				pointer.activate()
		return true
	if event.is_action_pressed("point"):
		if pointer.active == _rows:
			return false # The board handles free-cursor row and page clicks.
		if not walk.standing or pointer.active:
			return true
		var eye := walk.eye
		var ray := _mouse_ray(event as InputEventMouseButton)
		var hit := _hit(ray)
		if hit and hit.board:
			_use_board(hit)
			return true
		pointer.select(hit)
		if pointer.current:
			pointer.activate()
		elif ray.y < -0.001:
			_go(eye.global_position - ray * (eye.global_position.y / ray.y))
		return true
	if event.is_action_pressed("ui_down", true) or event.is_action_pressed("ui_up", true):
		if pointer.active == _rows:
			_board.move(1 if event.is_action_pressed("ui_down", true) else -1)
		return true
	if pointer.active == _rows and (event.is_action_pressed("ui_right", true) or event.is_action_pressed("ui_left", true)):
		_board.turn_page(1 if event.is_action_pressed("ui_right", true) else -1)
		return true
	return event.is_action("ui_accept") or (pointer.active != _rows and (event.is_action("ui_page_up") or event.is_action("ui_page_down")))
