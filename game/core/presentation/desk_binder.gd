extends Node

signal needs_you_changed(count: int)
signal preview_changed(key: String)
signal changed

const SessionState = preload("res://core/session.gd")
const WorldContract = preload("res://core/world_contract.gd")
const SeatWalk = preload("seat_walk.gd")
const Lounge = preload("lounge.gd")
const Seating = preload("seating.gd")
const Board = preload("operations_board.gd")
const Team = preload("desk_team.gd")
const Idle = preload("res://worlds/shared/idle_screen.gd")
const PaneFoley = preload("res://core/audio/pane_foley.gd")
const Pendant = preload("res://worlds/shared/pendant.gd")
const ROOM_COUNT := Seating.DESKS / Seating.ROOM
## One shared read budget for all floors.
const PREVIEW_DESKS := 4
const PREVIEW_EVERY := 1000
## Only pending reads and tool activity expire. The reply belongs to the conversation.
const PREVIEW_TTL := 12000
const MID_TURN := ["working", "blocked"]

class Hire:
	var place: Vector2i
	var machine: String
	var workspace: String
	var pane: String
	var kind: String
	var expires: int
	var provisional := ""
	var terminal := ""
	var seen := false

	# An old selection can remain away beside its live successor, but two
	# live rows for one pane are ambiguous. Never choose by roster order.
	func pane_key(agents: Dictionary) -> String:
		var candidate := ""
		for key: String in agents:
			var row: Dictionary = agents[key]
			if row.get("machineId") != machine or row.get("paneId") != pane:
				continue
			seen = true
			if row.get("freshness") != "live":
				continue
			if not candidate.is_empty():
				return ""
			candidate = key
		return candidate

class Floor:
	var machine: String
	var rooms: PackedStringArray
	var part := ""
	var machine_id := ""
	var can_drive := false
	var waiting := 0 # Lead desks asking for input.

	func _init(name: String, labels: PackedStringArray, drive := false) -> void:
		machine = name
		rooms = labels
		can_drive = drive

class Station:
	var slot: Node3D
	var desk: Node3D
	var trip: SeatWalk
	var cues := preload("desk_cues.gd").new()
	var team: Team
	var screen: Idle
	var key := ""
	var shown := []
	var shown_preview := [] # Replies and expiry also paint the screen between renders.

# Stations are reused across floors. Only the verified lead owns this content.
class Preview:
	var occupant: Array
	var turn := []
	var meta := []
	var finish := []
	var final := false
	var conversation := ""
	var prompt := ""
	var work := {} # The turn in progress. Empty at rest.
	var reply := ""
	var action := ""
	var ask := ""
	var asked := -1
	var retry := false
	var revision_queued := false

	func contents() -> Array:
		return [reply, action, prompt, work]

var stations: Array[Station] = []
var seating := Seating.new()
var current_floor := 1
var floors: Array[Floor] = []
var needs_you := 0
var board := Board.new()
var rack := preload("helper_rack.gd").new()
var stale := false
# Desk range follows this eye, not an overview camera peeking from above.
var range_eye: Camera3D
var _next_age := 0
var _next_screen_age := 0
var _helpers := 0
var _session: SessionState
var _hire: Hire
var _watch: Array = []
var _signs: Array[Label3D] = []
var neon_signs: Array[Node3D] = []
var _room: Node3D
var pr_boards := preload("pr_boards.gd").new()
var _previews: Dictionary[String, Preview] = {}
# Dictionary insertion order gives one FIFO slot per lead, including during a read.
var _queued: Dictionary[String, bool] = {}
var _priority_preview := ""
var _asks := 0
const LIVE_SPILL_COLOR := Color("b8e0ea")
const LIVE_SPILL_HOLD := 0.85
const LIVE_SPILL_WINDOW := 0.6
const LIVE_SPILL_MIN_GLYPHS := 6

var _next_preview := 0
var _next_preview_batch := 0
var _clock: Object
var _spill_foley := PaneFoley.new()
var _live_spill_key := ""
var _live_spill_ttl := 0.0
var _live_spill_batches: Array[Vector2] = []
var _spill_clock := 0.0
var _preview_clock := 0


func mount(session: SessionState, room: Node3D, path := "user://seating.json") -> void:
	_session = session
	_room = room
	var atmosphere := room.get_node_or_null("Atmosphere")
	var clock: Variant = atmosphere.get("clock") if atmosphere else null
	_clock = clock if clock is Object else null
	var profile := WorldContract.profile_of(room)
	if profile.playable:
		seating.configure(path)
		for i in ROOM_COUNT:
			_signs.append(room.get_node_or_null("room_sign_%d" % (i + 1)) as Label3D)
		if room.has_method(&"mount_room_decorations"):
			room.call(&"mount_room_decorations", self)
		if profile.floor_plan:
			var board_places := profile.floor_plan.pr_boards()
			if not board_places.is_empty():
				pr_boards.mount(session, room, board_places)
	add_child(pr_boards)
	for slot: Node3D in room.find_children("desk_slot_*", "Node3D", true, false):
		var station := Station.new()
		stations.append(station)
		station.slot = slot
		if not profile.playable:
			break
		station.desk = _find_mounted_desk(slot)
		if not station.desk and profile.desk_scene:
			station.desk = profile.desk_scene.instantiate() as Node3D
			slot.add_child(station.desk)
		if station.desk:
			var pendant: Pendant = slot.get_meta(&"pendant") if slot.has_meta(&"pendant") else null
			station.cues.mount(station.desk, pendant)
			station.screen = station.desk.get_node_or_null("Terminal/Idle") as Idle
			station.team = Team.new()
			station.desk.add_child(station.team)
	WorldContract.find_anchor(room, "rack").add_child(rack)
	rack.position = profile.rack_position
	rack.scale = profile.rack_scale
	WorldContract.find_anchor(room, "board").add_child(board)
	board.position = profile.board_position
	session.desk_in_range = _in_range
	session.desk_for_agent = desk_for_agent
	session.link.state_changed.connect(_refresh)
	session.link.received.connect(_received)
	session.focus_changed.connect(_focus_changed)
	session.mirror.changed.connect(_refresh)
	session.comfort.changed.connect(_refresh)
	_refresh()


func _exit_tree() -> void:
	if not _session:
		return
	if _session.desk_in_range == _in_range:
		_session.desk_in_range = Callable()
	if _session.desk_for_agent == desk_for_agent:
		_session.desk_for_agent = Callable()
	if _session.link.state_changed.is_connected(_refresh):
		_session.link.state_changed.disconnect(_refresh)
	if _session.link.received.is_connected(_received):
		_session.link.received.disconnect(_received)
	if _session.focus_changed.is_connected(_focus_changed):
		_session.focus_changed.disconnect(_focus_changed)
	if _session.mirror.changed.is_connected(_refresh):
		_session.mirror.changed.disconnect(_refresh)
	if _session.comfort.changed.is_connected(_refresh):
		_session.comfort.changed.disconnect(_refresh)


static func _find_mounted_desk(slot: Node3D) -> Node3D:
	if slot.has_meta(&"desk_node"):
		var mounted: Variant = slot.get_meta(&"desk_node")
		if mounted is Node3D and is_instance_valid(mounted):
			return mounted
	var hero := slot.get_node_or_null("HeroDesk") as Node3D
	if hero:
		return hero
	for child in slot.get_children():
		if child is Node3D and child.has_node("monitor_surface"):
			return child as Node3D
	return null


func _can_drive(machine_id: String) -> bool:
	if _session.is_machine_hidden(machine_id):
		return false
	var machine: Dictionary = _session.mirror.machines.get(machine_id, {})
	return not machine_id.strip_edges().is_empty() and machine.get("id", machine_id) == machine_id \
		and machine.get("state") == "connected" and machine.get("freshness") == "live" \
		and machine.get("drive") is bool and machine.drive


func _live_link() -> bool:
	return is_inside_tree() and _session and _session.link.state == SessionState.Link.State.READY \
		and _session.link.host_state == "connected" and not _session.mirror.needs_snapshot


func can_drive_machine(machine_id: String) -> bool:
	return _live_link() and _can_drive(machine_id)


func drive_machine(floor_number: int) -> String:
	if not _live_link() or floor_number < 1 or floor_number > seating.floor_count:
		return ""
	var owner := seating.floor_machine(floor_number)
	return owner if _can_drive(owner) else ""


func _live_desk(floor_number: int, desk_number: int) -> bool:
	return _live_link() and floor_number >= 1 and floor_number <= seating.floor_count and desk_number >= 1 \
		and desk_number <= stations.size() and is_instance_valid(stations[desk_number - 1].desk)


func prepare_lounge() -> void:
	if stations.size() != Seating.DESKS:
		return
	var world := WorldContract.profile_of(_room).id
	for i in Seating.LOUNGE_SEATS:
		var station := Station.new()
		station.desk = Lounge.new(world, i)
		station.slot = station.desk
		_room.add_child(station.desk)
		station.screen = station.desk.get_node("Terminal/Idle") as Idle
		station.cues.mount(station.desk)
		station.team = Team.new()
		station.team.position = Vector3(0.52, -0.25, 0.28)
		station.desk.add_child(station.team)
		stations.append(station)
	var pillows := _room.find_child("Pillows", true, false) as MeshInstance3D
	if pillows:
		Lounge.split_pillows(pillows, stations.slice(Seating.DESKS).map(func(station: Station) -> Node3D: return station.desk))


func move_lead(key: String, destination: int, map: RID) -> bool:
	if not _live_link() or seating.location(key).x != current_floor or destination > stations.size():
		return false
	var origins: Dictionary[String, Transform3D] = {}
	var states: Dictionary[String, Dictionary] = {}
	if not _session.reduced_motion and NavigationServer3D.map_get_iteration_id(map) > 0:
		for number: int in [seating.location(key).y, destination]:
			var station := stations[number - 1]
			if station.cues.actor:
				origins[station.key] = station.cues.actor.global_transform
				states[station.key] = station.trip.state() if station.trip \
					else {"couch": station.desk, "u": 1.0} if station.desk is Lounge else {}
	if not seating.move_lead(key, destination):
		return false
	_refresh()
	for lead in origins:
		var place := seating.location(lead)
		if place.x == current_floor:
			var station := stations[place.y - 1]
			if station.cues.actor:
				station.trip = SeatWalk.new(station.cues.actor, origins[lead], map, station.cues.species(),
					station.desk as Lounge, states[lead])
	return true


func vacancy(floor_number: int, desk_number: int) -> Dictionary:
	if desk_number > Seating.DESKS or not _live_desk(floor_number, desk_number) or not seating.occupant(floor_number, desk_number).is_empty():
		return {}
	var owner := seating.floor_machine(floor_number)
	if not _can_drive(owner):
		return {}
	var project := seating.room_project(floor_number, desk_number)
	if not project.is_empty() and (project[0] != owner or project[1].strip_edges().is_empty()):
		return {}
	return {"machine_id":owner, "workspace_id":"" if project.is_empty() else project[1]}


# The caller correlates confirmation and request ID. Keep only the fields
# needed to recognize the new lead, never the request or its message.
func place_hire(floor_number: int, desk_number: int, receipt: Dictionary) -> void:
	if receipt.get("v") != 1 or receipt.get("type") != "hire.result" or receipt.get("status") != "started":
		return
	for field: String in ["machine_id", "workspace_id", "pane_id", "kind"]:
		var value: Variant = receipt.get(field)
		if not value is String or str(value).strip_edges().is_empty():
			return
	if receipt.machine_id != seating.floor_machine(floor_number):
		return
	_hire = Hire.new()
	_hire.place = Vector2i(floor_number, desk_number)
	_hire.machine = receipt.machine_id
	_hire.workspace = receipt.workspace_id
	_hire.pane = receipt.pane_id
	_hire.kind = receipt.kind
	_hire.expires = Time.get_ticks_msec() + 30000
	_refresh()


func _hire_key(agents: Dictionary) -> String:
	# Consume once unless the pane is still arriving or gaining an identity.
	var hire := _hire
	_hire = null
	var place := hire.place
	var project := seating.room_project(place.x, place.y)
	if not _live_desk(place.x, place.y) or not _can_drive(hire.machine) or Time.get_ticks_msec() >= hire.expires \
		or seating.floor_machine(place.x) != hire.machine or (not project.is_empty() and project != [hire.machine, hire.workspace]):
		return ""
	var candidate := hire.pane_key(agents)
	var occupant := seating.occupant(place.x, place.y)
	if not occupant.is_empty() and occupant != candidate and occupant != hire.provisional:
		return ""
	if candidate.is_empty():
		if not hire.seen:
			_hire = hire
		return ""
	var lead: Dictionary = agents[candidate]
	var matched := _match_lead(hire, candidate, lead)
	return "" if matched == occupant else matched


func _match_lead(hire: Hire, key: String, lead: Dictionary) -> String:
	if lead.get("workspaceId") != hire.workspace or Board._helper(lead) \
		or (not hire.terminal.is_empty() and lead.get("terminalId") != hire.terminal):
		return ""
	# A shell may precede harness detection. Track its identity without moving it.
	var terminal := key.begins_with("term:")
	var shell: bool = terminal and not lead.get("agentKind")
	if not shell and lead.get("agentKind") != hire.kind:
		return ""
	if terminal or key.begins_with("selection:"):
		hire.provisional = key
		hire.terminal = lead.get("terminalId") if lead.get("terminalId") is String else ""
		_hire = hire
	return "" if shell else key


func desk_for_agent(key: String) -> Node3D:
	var place := seating.location(key)
	if place.x != current_floor or place.y > stations.size():
		return null
	var station := stations[place.y - 1]
	return station.desk if station.desk else station.slot


# Snapshot both ends of a helper selection. Status and label edits are not
# identity changes, but moving a terminal or replacing a parent is.
func identity(key: String) -> Array:
	if stale or not desk_for_agent(key):
		return []
	var result := [seating.location(key)]
	var lead := seating.lead_for(key)
	while true:
		var row: Dictionary = _session.mirror.agents.get(key, {})
		if row.is_empty() or _session.is_agent_hidden(row):
			return []
		result.append(_agent_identity(key, row))
		if key == lead:
			break
		key = row.parentKey
	return result


func _agent_identity(key: String, row: Dictionary) -> Array:
	var target: Dictionary = row.target if row.get("target") is Dictionary else {}
	return [key, row.get("machineId"), row.get("workspaceId"), row.get("paneId"),
		row.get("terminalId"), row.get("agentKind"), target.get("binding"), row.get("parentKey"), row.get("helper", false)]


func travel(number: int) -> void:
	if number < 1 or number > seating.floor_count or number == current_floor:
		return
	# Leaving a desk can pack its floor away. Refresh follows the new number.
	current_floor = number
	_session.depart()
	_refresh()


func share_seen(key: String) -> void:
	if key.is_empty() or not is_inside_tree() or not _session.has_input_focus \
		or _session.link.state != SessionState.Link.State.READY or _session.mirror.needs_snapshot:
		return
	var agent: Dictionary = _session.mirror.agents.get(key, {})
	if agent.is_empty() or _session.is_agent_hidden(agent) or Board._helper(agent) or agent.get("freshness", "live") != "live":
		return
	if agent.get("attention") == "done" and agent.get("finish") and not agent.get("finishSeen", false):
		_session.link.send({"v":1, "type":"seen.share", "agent_key":key, "finish":agent.finish})


func _focus_changed(key: String) -> void:
	if not is_inside_tree():
		return
	_spill_foley.clear()
	_clear_live_spill()
	_watch = identity(key)
	if seating.packing_held:
		_refresh()
	else:
		_render()
	if _watch.is_empty():
		return
	share_seen(key)


func _refresh() -> void:
	if not is_inside_tree():
		return
	var agents := _session.visible_agents()
	var machines := _session.visible_machines()
	var prior := seating.bookmark(current_floor)
	var hire_mark := seating.bookmark(_hire.place.x) if _hire else []
	var place_requested := _hire.place if _hire else Vector2i.ZERO
	seating.reconcile(agents, _hire_key(agents) if _hire else "", place_requested, machines, _session.focused_agent_key)
	if seating.has_lounge_occupants():
		prepare_lounge()
	if _hire:
		var hire_floor := seating.find_floor(hire_mark)
		if hire_floor and seating.floor_machine(hire_floor) == _hire.machine:
			_hire.place.x = hire_floor
		else:
			_hire = null
	var next_floor := seating.find_floor(prior, true)
	current_floor = next_floor if next_floor else mini(current_floor, seating.floor_count)
	var link := _session.link
	stale = link.state == SessionState.Link.State.RECONNECTING or link.host_state == "reconnecting" or _session.mirror.needs_snapshot
	var count := 0
	_helpers = 0
	var places := {}
	for key: String in _previews.keys():
		if not agents.has(key):
			_previews.erase(key)
			_queued.erase(key)
	for key: String in agents:
		var agent: Dictionary = agents[key]
		var place := seating.location(key)
		_check_preview(key, agent, place.x != 0)
		if place.x:
			places[key] = place
			if Board._helper(agent) and agent.get("attention") == "working":
				_helpers += 1
		if agent.get("needsYou", false):
			count += 1
	if count != needs_you:
		needs_you = count
		needs_you_changed.emit(count)
	rack.update(_helpers, stale, _session.reduced_motion)
	board.reduced = _session.reduced_motion
	board.set_directory(places)
	_update_board()
	_labels()
	_show_pull_requests()
	var focus := _session.focused_agent_key
	if not focus.is_empty():
		var now := identity(focus)
		if now.is_empty() or (not _watch.is_empty() and now != _watch):
			_session.depart()
			return # focus_changed repaints after revocation
		_watch = now
	_render()


func _update_board() -> void:
	var now := roundi(Time.get_unix_time_from_system() * 1000)
	board.update(_session.visible_agents(), _session.visible_machines(), seating, stale, now)
	_next_age = Time.get_ticks_msec() + 5000


# Validate once per owner so an identity from one floor can't label another.
func _machine_names() -> Dictionary[String, String]:
	var names: Dictionary[String, String] = {}
	var machines := _session.visible_machines()
	for owner: String in machines:
		var source: Dictionary = machines[owner]
		names[owner] = Board.display_name(source.get("name"), {"machineId":owner})
	for agent: Dictionary in _session.visible_agents().values():
		var owner: Variant = agent.get("machineId")
		if owner is String and names.has(owner):
			names[owner] = Board.display_name(names[owner], agent)
	return names


func _room_label(number: int, start: int) -> String:
	var title := ""
	for n in range(start, start + Seating.ROOM):
		var key := seating.occupant(number, n)
		if key.is_empty():
			continue
		if stale:
			return "Workspace"
		title = "Workspace"
		# A room-mate may supply a name missing from the first terminal.
		var agent: Dictionary = _session.mirror.agents[key]
		var workspace := Board.display_name(agent.get("workspaceLabel"), agent)
		if workspace:
			return workspace
	return title


func _labels() -> void:
	floors.clear()
	var names := _machine_names()
	var by_owner: Dictionary[String, Array] = {}
	var visible := _session.visible_agents()
	for number in range(1, seating.floor_count + 1):
		var owner := seating.floor_machine(number)
		var machine: String = names.get(owner, "")
		var labels := PackedStringArray()
		for i in ROOM_COUNT:
			labels.append(_room_label(number, i * Seating.ROOM + 1))
		var entry := Floor.new(machine if machine else "Machine", labels, can_drive_machine(owner))
		entry.machine_id = owner
		for n in range(1, stations.size() + 1):
			var key := seating.occupant(number, n)
			var lead: Dictionary = visible.get(key, {})
			if lead and Board.Team.new(lead, seating.helpers(key), visible).priority == Board.Team.Priority.INPUT:
				entry.waiting += 1
		floors.append(entry)
		var group: Array = by_owner.get_or_add(owner, [])
		group.append(entry)
	# Floors of one machine need not be adjacent. Never reorder physical addresses.
	for group: Array in by_owner.values():
		if group.size() > 1:
			for i in group.size():
				var entry: Floor = group[i]
				entry.part = "%d of %d" % [i + 1, group.size()]
	if not _signs.is_empty() or (is_instance_valid(_room) and _room.has_method(&"paint_room_decorations")):
		_paint_labels(floors[current_floor - 1])


func _show_pull_requests() -> void:
	if pr_boards.boards.is_empty():
		return
	var projects: Array[Array] = []
	for i in ROOM_COUNT:
		projects.append(seating.room_project(current_floor, i * Seating.ROOM + 1))
	var owner := seating.floor_machine(current_floor)
	var pc := "this PC" if owner == "local" else floors[current_floor - 1].machine
	var ahead := []
	for number in range(1, seating.floor_count + 1):
		var other := seating.floor_machine(number)
		var source: Dictionary = _session.mirror.machines.get(other, {})
		if other != owner and other not in ahead and source.get("state") == "connected":
			ahead.append(other)
	pr_boards.show_rooms(projects, current_floor, pc, _live_link() and not stale, ahead)
	for i in pr_boards.boards.size():
		pr_boards.boards[i].inscribe(Board._short(floors[current_floor - 1].rooms[i], 32))


func _paint_labels(entry: Floor) -> void:
	var paint_decor := is_instance_valid(_room) and _room.has_method(&"paint_room_decorations")
	for i in ROOM_COUNT:
		var title := Board._short(entry.rooms[i], 36)
		if i < _signs.size() and is_instance_valid(_signs[i]):
			var inscription := title if title else "Vacant"
			Team.fit_inscription(_signs[i], inscription, .00205, 2.32)
			var back := _signs[i].get_node_or_null("BackInscription") as Label3D
			if back:
				Team.fit_inscription(back, inscription, .00205, 2.32)
		if paint_decor:
			_room.call(&"paint_room_decorations", i, title)


func _render() -> void:
	var agents := _session.visible_agents()
	var selected := _session.focused_agent_key
	var now := roundi(Time.get_unix_time_from_system() * 1000.0)
	if not _live_spill_key.is_empty() and selected != _live_spill_key:
		_clear_live_spill()
	board.set_process_unhandled_input(selected.is_empty())
	for i in stations.size():
		var station := stations[i]
		var next := seating.occupant(current_floor, i + 1)
		if station.trip and station.key != next:
			station.trip.finish()
			station.trip = null
		var previous := station.key
		station.key = next
		if station.desk is Lounge:
			var couch := station.desk as Lounge
			# Only a pet that walks off leaves its laptop to shut behind it.
			if station.key != previous and seating.location(previous).x != current_floor:
				couch.present(false, true, false, true, 0.0)
			couch.visible = not station.key.is_empty() or couch.laptop.shown > 0.0
		var lead: Dictionary = agents.get(station.key, {})
		var members: Array[Dictionary] = []
		for helper in seating.helpers(station.key):
			members.append(agents[helper])
		var preview: Preview = _previews.get(station.key) if station.screen else null
		var inputs := [current_floor, station.key, lead, members, selected, stale, _session.reduced_motion]
		if inputs == station.shown and (preview.contents() if preview else []) == station.shown_preview:
			continue
		station.shown = inputs.duplicate(true) # The mirror can edit nested rows in place.
		station.slot.set_meta(&"agent_key", station.key)
		station.cues.apply(lead, stale, _session.reduced_motion)
		station.cues.set_focused(selected == station.key)
		if selected != station.key:
			station.cues.output(0, Color.BLACK)
		if station.team:
			if station.screen:
				station.screen.show_agent(lead, stale, now, true)
				_paint_preview(station, preview)
			station.team.apply(current_floor, i + 1, lead, members, selected, stale, _session.reduced_motion)
	changed.emit()


# Copy scalar fields: the mirror can edit rows in place.
func _check_preview(key: String, lead: Dictionary, seated: bool) -> void:
	var abilities: Dictionary = lead.capabilities if lead.get("capabilities") is Dictionary else {}
	var machine: Dictionary = _session.visible_machines().get(lead.get("machineId", ""), {})
	if not seated or not _live_link() or machine.get("state") != "connected" or machine.get("freshness") != "live" \
			or lead.get("freshness") != "live" or not lead.get("previewStamp") or lead.get("refusal") \
			or Board._helper(lead) or abilities.get("reply_final") != true:
		_previews.erase(key)
		_queued.erase(key)
		return
	var occupant := [_agent_identity(key, lead), lead.previewStamp]
	var preview: Preview = _previews.get(key)
	if not preview or preview.occupant != occupant:
		preview = Preview.new()
		preview.occupant = occupant
		_previews[key] = preview
	var finish: Dictionary = lead.finish if lead.get("finish") is Dictionary else {}
	var plan: Dictionary = lead.plan if lead.get("plan") is Dictionary else {}
	var turn := [finish.duplicate(), lead.get("attention"), lead.get("changedAt"), lead.get("pendingPrompt")]
	var meta := [lead.get("previewRevision"), lead.get("snippet"), plan.get("current"), plan.get("done"), plan.get("total"),
		lead.get("contextPercent"), lead.get("backgroundTasks")]
	if preview.turn != turn:
		var rested: bool = not preview.turn.is_empty() and preview.turn[1] not in MID_TURN
		preview.turn = turn
		preview.meta = meta
		preview.final = false
		preview.finish = []
		if lead.get("attention") not in MID_TURN:
			preview.work = {}
		elif rested:
			# The last exchange is not what the agent works on now.
			preview.work = {"steps":[]}
			preview.reply = ""
			preview.prompt = ""
		if lead.get("attention") == "done":
			# A replacement or re-admitted occupant must not inherit a queued toast.
			preview.finish = [preview.get_instance_id(), finish.duplicate(), lead.get("changedAt") if finish.is_empty() else null]
		preview.ask = ""
		preview.action = ""
		preview.revision_queued = false
		_queued[key] = true
	elif preview.meta != meta:
		var revision_changed: bool = preview.meta.is_empty() or preview.meta[0] != meta[0]
		preview.meta = meta
		if lead.get("attention") != "done":
			preview.revision_queued = false
			_queued[key] = true
		elif not preview.final and revision_changed and not _queued.has(key):
			preview.revision_queued = true
			_queued[key] = true


func finish_token(key: String) -> Array:
	return _previews[key].finish if _previews.has(key) else []


func finish_reply(key: String, token: Array) -> String:
	if token.is_empty() or token != finish_token(key):
		return ""
	var preview := _previews[key]
	return preview.reply if preview.final else ""


# The finish edge already queued a fresh read. Allow one poll tick plus remote
# finish latency and scheduling slack, never the desk's 12 s retry timer.
func prioritize_finish(key := "", token: Array = []) -> float:
	_priority_preview = ""
	if token.is_empty() or token != finish_token(key) or key == _session.focused_agent_key:
		return 0.0
	if _previews[key].final:
		return 0.0
	if _previews[key].ask:
		return 3.25
	if not _queued.has(key):
		return 0.0
	_priority_preview = key
	return 3.5


func _paint_preview(station: Station, preview: Preview) -> void:
	station.shown_preview = preview.contents().duplicate(true) if preview else []
	if preview:
		station.screen.show_preview(preview.reply, preview.action, false, preview.prompt, preview.work)
	else:
		station.screen.show_preview("", "", false, "")


func _update_screen_ages(now := -1) -> void:
	var stamp := now if now >= 0 else roundi(Time.get_unix_time_from_system() * 1000.0)
	for station in stations:
		if station.screen:
			station.screen.refresh_age(stamp)
	_next_screen_age = Time.get_ticks_msec() + 5000


# Expire only pending reads and actions. An unanswered read gets one retry at the tail.
func _poll_previews(now: int) -> void:
	_preview_clock = now
	if not _live_link() or stale:
		return
	for key: String in _previews:
		var preview := _previews[key]
		if now - preview.asked <= PREVIEW_TTL:
			continue
		if preview.ask:
			preview.ask = ""
			if not preview.retry and not _queued.has(key):
				_queued[key] = false
		if preview.action:
			preview.action = ""
			for station in stations:
				if station.key == key and station.screen:
					_paint_preview(station, preview)
	var urgent := not _priority_preview.is_empty() and _queued.has(_priority_preview)
	var batch := now >= _next_preview_batch
	if (not batch and not urgent) or _queued.is_empty():
		return
	var sent := 0
	var keys := _queued.keys()
	if urgent:
		keys.erase(_priority_preview)
		keys.push_front(_priority_preview)
	for key: String in keys:
		if not batch and key != _priority_preview:
			break
		var preview := _previews[key]
		if preview.ask or key == _session.focused_agent_key:
			continue
		preview.retry = not _queued[key]
		preview.revision_queued = false
		_queued.erase(key)
		_asks += 1
		preview.ask = "desk-%d" % _asks
		preview.asked = now
		if batch:
			_next_preview_batch = now + PREVIEW_EVERY
		_session.link.send({"v":1, "type":"desk.preview.read", "id":preview.ask, "agent_key":key})
		sent += 1
		if sent == PREVIEW_DESKS or not _live_link():
			break


func _preview(frame: Dictionary) -> void:
	var key := str(frame.get("agent_key", ""))
	var preview: Preview = _previews.get(key)
	if not preview or not _live_link() or stale:
		return
	if frame.type == "desk.preview.changed":
		preview.revision_queued = false
		_queued[key] = true
		return
	if not preview.ask or preview.ask != frame.get("id"):
		return
	preview.ask = ""
	var conversation := str(frame.get("conversation", ""))
	var reply := Idle._clean_text(frame.get("text"))
	var user_prompt := Idle._clean_text(frame.get("prompt"), Idle.MAX_PROMPT_CHARS)
	var work: Dictionary = frame.work if frame.get("work") is Dictionary else {}
	# A turn in progress owns the glass, even before the agent says anything.
	if reply or work or conversation != preview.conversation:
		preview.reply = reply
		preview.prompt = user_prompt
		preview.work = work
	elif preview.reply.is_empty():
		preview.prompt = user_prompt
	preview.conversation = conversation
	preview.final = frame.get("final") == true and not reply.is_empty() and not preview.finish.is_empty()
	if preview.final and preview.revision_queued:
		preview.revision_queued = false
		_queued.erase(key)
	preview.action = Idle.clean_action(frame.get("command"))
	preview_changed.emit(key)
	for station in stations:
		if station.key == key and station.screen:
			_paint_preview(station, preview)
			break


func _received(frame: Dictionary) -> void:
	if frame.type == "link.state":
		_refresh()
	elif frame.type in ["desk.preview", "desk.preview.changed"]:
		_preview(frame)
	elif str(frame.type).begins_with("desk.terminal."):
		_terminal_spill(frame)


func _clear_live_spill() -> void:
	_live_spill_key = ""
	_live_spill_ttl = 0.0
	_live_spill_batches.clear()


func _prune_live_spill() -> void:
	while not _live_spill_batches.is_empty() and _spill_clock - _live_spill_batches[0].x > LIVE_SPILL_WINDOW:
		_live_spill_batches.pop_front()


func _terminal_spill(frame: Dictionary) -> void:
	var key := _session.focused_agent_key
	if key.is_empty() or key != _session.desk_agent_key or frame.get("next_agent_key", frame.get("agent_key")) != key:
		return
	var kind := str(frame.type)
	if kind == "desk.terminal.status":
		_spill_foley.clear()
		var had_live := _live_spill_key == key
		_clear_live_spill()
		if had_live:
			_apply_output(key, 0.0, Color.BLACK)
		return
	var added := _spill_foley.appended_glyphs(frame)
	if added <= 0:
		return
	_prune_live_spill()
	_live_spill_batches.append(Vector2(_spill_clock, float(added)))
	var total := 0
	for batch: Vector2 in _live_spill_batches:
		total += int(batch.y)
	if total < LIVE_SPILL_MIN_GLYPHS:
		return
	var bps := clampf(float(mini(64, total)) * 16.0, 96.0, 512.0)
	_live_spill_key = key
	_live_spill_ttl = LIVE_SPILL_HOLD
	_apply_output(key, bps, LIVE_SPILL_COLOR)


func _process(delta: float) -> void:
	var tick := Time.get_ticks_msec()
	if _hire and tick >= _hire.expires:
		_hire = null
	if tick >= _next_age and board.visible:
		_update_board()
	if tick >= _next_screen_age:
		_update_screen_ages()
	var camera := get_viewport().get_camera_3d()
	var hour := -1.0
	if is_instance_valid(_clock):
		var raw_hour: Variant = _clock.get("hour")
		if raw_hour is float:
			hour = raw_hour
	for station in stations:
		if station.trip and not station.trip.advance(delta, _session.reduced_motion):
			station.trip = null
		if station.desk is Lounge:
			(station.desk as Lounge).present(not station.key.is_empty(), station.trip == null,
				not station.key.is_empty() and station.key == _session.focused_agent_key, _session.reduced_motion, delta)
		if station.cues.actor:
			station.cues.advance(delta, hour)
			if camera:
				station.cues.gaze(camera.global_position, camera.global_position.distance_to(station.slot.global_position))
		if camera and station.team:
			for helper: Node3D in station.team.targets().values():
				if helper.has_method(&"set_attention"):
					helper.call(&"set_attention", helper.to_local(camera.global_position), camera.global_position.distance_to(helper.global_position))
	if tick >= _next_preview:
		_next_preview = tick + 250
		_poll_previews(tick)
	_spill_clock += delta
	var key := _session.focused_agent_key
	if not key.is_empty() and not _in_range(key):
		_session.depart()
	else:
		_prune_live_spill()
		if _live_spill_ttl > 0.0:
			_live_spill_ttl -= delta
			if _live_spill_ttl <= 0.0:
				var prev := _live_spill_key
				_live_spill_key = ""
				_live_spill_ttl = 0.0
				if not prev.is_empty():
					_apply_output(prev, 0.0, Color.BLACK)


func _in_range(key: String) -> bool:
	var camera := range_eye if is_instance_valid(range_eye) else get_viewport().get_camera_3d()
	var desk := desk_for_agent(key)
	return not stale and camera and desk and camera.global_position.distance_to(desk.global_position) <= 8.0


func output(agent_key: String, bytes_per_second: float, spill_color: Color) -> void:
	_clear_live_spill()
	_apply_output(agent_key, bytes_per_second, spill_color)


func _apply_output(agent_key: String, bytes_per_second: float, spill_color: Color) -> void:
	if agent_key.is_empty() or agent_key != _session.focused_agent_key or agent_key != _session.desk_agent_key:
		return
	if not _in_range(agent_key):
		_session.depart()
		return
	var station := stations[seating.location(agent_key).y - 1]
	if station.cues.steam and station.key == agent_key:
		station.cues.output(clampf(bytes_per_second / 512.0, 0, 1), spill_color)
