extends "res://tests/interaction/desktop_case.gd"

const HeldCard = preload("res://core/interaction/held_card.gd")
const Details = preload("res://core/presentation/pr_details.gd")
const PrBoard = preload("res://core/presentation/pr_board.gd")
const PrCard = preload("res://core/presentation/pr_card.gd")
const URL := "https://github.com/garden/tools/pull/4"
const FULL := {"url":URL, "author":"fern", "head":"vents", "base":"main", "review":"approved", "threads":2,
	"checks":{"passed":3, "failed":5, "running":1, "names":["Lint", "Frost", "Wind", "Rain"]},
	"additions":120, "deletions":34, "files":7, "opened_at":1000.0, "body":"Why\n\nIt was dry."}

var tree := Engine.get_main_loop() as SceneTree
var root := tree.root
var session := root.get_node("Session") as SessionState
var peer := Peer.new()
var loader := Loader.new()
var settings := Card.new()
var held: HeldCard
var opened: Array[String] = []
var _saved := [session.link, session.mirror, session.reduced_motion, root.size]
var _map: RID


func _agent(key: String, machine: String, workspace: String) -> Dictionary:
	return {"key":key, "label":key, "machineId":machine, "workspaceId":workspace, "workspaceLabel":workspace,
		"paneId":key, "terminalId":key, "agentKind":"pi", "freshness":"live", "attention":"idle"}


func _office(still := true) -> void:
	root.size = Vector2i(1280, 720)
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	session.reduced_motion = still
	root.add_child(loader)
	settings.hide()
	root.add_child(settings)
	loader.switch_to(&"meridian")
	loader.binder.seating.configure("")
	var machines := {}
	for id: String in ["local", "west"]:
		machines[id] = {"name":id.capitalize(), "state":"connected", "freshness":"live", "drive":true}
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":machines, "agents":{
		"a":_agent("a", "local", "w1"), "b":_agent("b", "local", "w2"), "c":_agent("c", "west", "w1")}})
	_show([_row(4), _row(3, "blocked", {"reason":"checks_failed"}), _row(2, "waiting"), _row(1, "draft")])
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, settings, loader.binder)
	controls.set_physics_process(false)
	held = controls.held
	held.open_url = func(url: String) -> Error:
		opened.append(url)
		return OK
	for tick in 240:
		controls.advance(1.0 / 60)
	_map = _navigation_map()
	peer.frames.clear()


func _done() -> void:
	for tween in tree.get_processed_tweens():
		tween.kill()
	loader.free()
	settings.free()
	NavigationServer3D.free_rid(_map)
	session.link = _saved[0]
	session.mirror = _saved[1]
	session.reduced_motion = _saved[2]
	root.size = _saved[3]
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})


func _row(number: int, state := "ready", extra := {}) -> Dictionary:
	return {"id":"%016x" % number, "number":number, "title":"Change %d" % number, "state":state}.merged(extra, true)


## A card whose host also serves the description.
func _full(number: int, state := "ready", extra := {}) -> Dictionary:
	return _row(number, state, extra.merged({"full":true}))


func _show(rows: Array) -> void:
	peer.receive({"v":1, "type":"prs.board", "machine_id":"local", "workspace_id":"w1", "cards":rows, "more":0})


func _board() -> PrBoard:
	return loader.binder.pr_boards.boards[0]


func _card(number: int) -> PrCard:
	return _board().cards.get("%016x" % number)


func _stand(number: int, distance := 1.6, across := 0.0) -> void:
	var board := _board()
	controls.walk.body.global_position = board.global_position + board.global_basis.z * distance + board.global_basis.x * across
	controls.walk.eye.look_at(_card(number).global_position)
	for tick in 20:
		controls.advance(0.05)


func _press(code: Key) -> void:
	for down: bool in [true, false]:
		var key := InputEventKey.new()
		key.keycode = code
		key.pressed = down
		root.push_input(key)


func _click() -> void:
	for down: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = Vector2(root.size) / 2
		click.pressed = down
		root.push_input(click)


func _same(a: Variant, b: Variant) -> bool:
	return a == b


func _tell(detail: Dictionary, id := "") -> void:
	peer.receive({"v":1, "type":"prs.detail", "id":id if id else str(_asked()[-1].id)}.merged(detail))


## What a host without the fork's page can tell.
func _official(detail: Dictionary) -> Dictionary:
	var known := detail.duplicate()
	for key: String in ["additions", "deletions", "files", "opened_at", "body"]:
		known.erase(key)
	return known


func _asked() -> Array:
	return peer.frames.filter(func(frame: Dictionary) -> bool: return frame.type == "prs.open")


func _asked_full() -> bool:
	var frame: Dictionary = _asked()[-1]
	return frame.has("full")


func _returned() -> Array:
	return peer.frames.filter(func(frame: Dictionary) -> bool: return frame.type == "prs.close")


func _shown(id: String) -> bool:
	var value: Label = held.details.facts[id]
	return value.get_parent_control().visible


func _value(id: String) -> String:
	var value: Label = held.details.facts[id]
	return value.text


func _on_card() -> bool:
	var target := controls._action_target()
	return target != null and target.card != null


func _free(message: String) -> void:
	check(not held.holding and not held.visible and controls._roaming(), message)
	for number: int in [4, 3, 2, 1]:
		check(not _card(number) or _card(number).visible, "%s: #%d hangs in its slot" % [message, number])


func test_a_card_in_reach_shows_a_prompt_and_e_a_click_or_enter_lifts_it() -> void:
	_office()
	for number: int in [4, 3, 2, 1]:
		_stand(number)
		var target := controls._action_target()
		check(target != null and target.action == "Pick up #%d" % number and target.card == _card(number), "Aim at #%d" % number)
		check(controls._aimed == _card(number) and _card(number)._edge.visible, "The aimed card has a brass edge")
	var ways: Array[Callable] = [_press.bind(KEY_E), _press.bind(KEY_ENTER), _click]
	for way in ways:
		_stand(3)
		var at := controls.walk.body.global_position
		way.call()
		check(held.holding and held.visible and not _card(3).visible, "Lifted, with its slot left empty")
		check(_same(_asked()[-1], {"v":1, "type":"prs.open", "id":held._request, "machine_id":"local", "workspace_id":"w1", "card_id":"%016x" % 3}),
			"Asks by the card's id and its room")
		for tick in 30:
			controls.advance(0.05)
		check(controls.walk.body.global_position.is_equal_approx(at) and not controls.walk.moving and not controls._fade.visible,
			"Neither walks nor travels")
		_press(KEY_E)
		_free("Put back")
	check(opened.is_empty(), "Picking up never opens the browser")
	_done()


func test_only_the_front_of_a_near_card_in_plain_view_can_be_aimed_at() -> void:
	_office()
	_stand(4, 4.2)
	check(not _on_card(), "Too far away")
	_stand(4, -1.0)
	check(not _on_card(), "Not through the back")
	_stand(4)
	var eye := controls.walk.eye.global_position
	var middle := eye.lerp(_card(4).global_position, 0.5)
	controls.pointer.walls.append(AABB(middle - Vector3.ONE * 0.05, Vector3.ONE * 0.1))
	check(controls._action_target() == null, "Not through a wall")
	controls.pointer.walls.pop_back()
	var station := loader.binder.stations[-1].desk as Node3D
	var home := station.global_transform
	station.global_position = Vector3(middle.x, 0, middle.z)
	check(not _on_card(), "Not through a desk")
	station.global_transform = home
	check(controls._action_target().card == _card(4), "In plain view again")
	for target in controls.pointer.targets:
		check(not target.card or not target.tabbable, "Cards stay out of the Tab tour")
	_done()


func test_enter_opens_the_page_and_e_or_escape_put_the_card_back() -> void:
	_office()
	_stand(4)
	_press(KEY_E)
	_press(KEY_ENTER)
	check(opened.is_empty() and held.holding, "No page before its address is known")
	for bad: String in ["http://github.com/a/b/pull/1", "https://github.com.evil.test/a", "https://example.com/", "file:///etc/passwd"]:
		_tell({"url":bad})
		_press(KEY_ENTER)
	check(opened.is_empty(), "Only github.com over https")
	_tell({"url":URL, "reading":true})
	_press(KEY_ENTER)
	check(opened == [URL] and held.holding, "Opens while the rest is still being read")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_press(KEY_E)
	check(held.holding, "Ignores keys while the browser has focus")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_press(KEY_ESCAPE)
	_free("Escape after coming back from the browser")
	check(not settings.visible, "Escape puts the card back and nothing else")
	check(_returned().size() == 1 and _same(_returned()[0].id, _asked()[0].id), "Tells the companion to stop reading")
	check(opened.size() == 1, "E and Escape never open the browser")
	_done()


func test_nothing_else_answers_while_a_card_is_held() -> void:
	_office()
	_stand(4)
	_press(KEY_E)
	var pose := controls.walk.eye.global_transform
	var frames := peer.frames.size()
	for code: Key in [KEY_TAB, KEY_V, KEY_R, KEY_X, KEY_W, KEY_F7]:
		_press(code)
	for code: Key in [KEY_F, KEY_A, KEY_O]:
		var chord := InputEventKey.new()
		chord.keycode = code
		chord.ctrl_pressed = true
		chord.shift_pressed = true
		chord.pressed = true
		root.push_input(chord)
	var motion := InputEventMouseMotion.new()
	motion.screen_relative = Vector2(80, 40)
	root.push_input(motion)
	Input.action_press("forward")
	Input.action_press("look_left")
	for tick in 20:
		controls.advance(0.05)
	Input.action_release("forward")
	Input.action_release("look_left")
	check(controls.walk.eye.global_transform.is_equal_approx(pose), "No walking or looking")
	check(held.holding and not settings.visible and not controls.palette.visible and not controls.picker.visible
		and not controls.overview.visible and not controls.dismiss.visible and not controls.pointer.current, "No other view opens")
	check(peer.frames.size() == frames, "Nothing is said or sent")
	_press(KEY_E)
	_free("Free again")
	_done()


func test_the_card_follows_its_pull_request_and_ignores_other_answers() -> void:
	_office()
	_show([_row(4), _full(3, "blocked", {"reason":"checks_failed"}), _row(2, "waiting"), _row(1, "draft")])
	_stand(3)
	_press(KEY_E)
	check(held.details.number.text == "#3" and held.details.title.text == "Change 3" and held.details.state.text == "Checks failed",
		"Shows what the board knows at once")
	_tell(FULL, "pr-0")
	check(held.details.body.text != "Why\n\nIt was dry.", "Ignores a late answer for another card")
	_tell(FULL)
	check(held.details.body.text == "Why\n\nIt was dry.", "Prints the description")
	_show([_row(4), _full(3, "merged", {"title":"Renamed"}), _row(2, "waiting"), _row(1, "draft")])
	check(held.holding and held.details.state.text == "Merged" and held.details.title.text == "Renamed" and held._lamp._stamp != null,
		"Merges in the player's hand")
	_show([_row(4)])
	_free("Its card left the board")
	_stand(4)
	_press(KEY_E)
	loader.binder.pr_boards.show_rooms(loader.binder.pr_boards._rooms, 2, "this PC", true)
	held.revalidate()
	_free("Another floor with the same room on the same board")
	_done()


func test_a_lost_link_or_another_floor_takes_the_card_away() -> void:
	_office()
	_stand(4)
	_press(KEY_E)
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":session.mirror.machines, "agents":{
		"a":_agent("a", "local", "w3"), "b":_agent("b", "local", "w2")}})
	controls._refresh()
	check(not held.holding and not held.visible, "Another workspace took the room")
	_done()
	peer = Peer.new()
	loader = Loader.new()
	settings = Card.new()
	_office()
	_stand(4)
	_press(KEY_E)
	peer.state = Peer.State.RECONNECTING
	check(not held.holding and not held.visible and (not _card(4) or _card(4).visible), "The link dropped")
	check(_returned().is_empty(), "Nothing is sent over a dropped link")
	_done()


func test_the_flight_turns_the_card_once_and_can_be_reversed() -> void:
	_office(false)
	_stand(4)
	_press(KEY_E)
	check(held._front.visible and not held._back.visible, "Leaves the board face up")
	var last := 0.0
	for tick in 8:
		held._process(0.05)
		check(held._front.visible != held._back.visible, "One side at a time")
		var side: Node3D = held._back if held._back.visible else held._front
		var eye := held._lens.global_position
		check(side.global_basis.z.dot(eye - side.global_position) > 0, "Never seen from behind, so never mirrored")
		check(held._flight > last, "Keeps moving")
		last = held._flight
	check(held._back.visible and held._flight >= 1 and not held.is_processing(), "Arrives in 0.4 s and rests")
	var up := held._back.global_basis.y.normalized()
	check(up.dot(controls.walk.eye.global_basis.y) > 0.999, "Upright in front of the player")
	_press(KEY_E)
	check(not held.holding and held.visible and controls._roaming(), "The way back holds nobody")
	held._process(0.1)
	var midway := held._flight
	_press(KEY_ESCAPE)
	check(held.holding and is_equal_approx(held._flight, midway), "Turns round from where it is")
	_press(KEY_E)
	held._process(1)
	_free("Landed")
	check(not held.is_processing(), "Idle again")
	_done()


func test_reduced_motion_opens_and_closes_at_once() -> void:
	_office()
	_stand(4)
	_press(KEY_E)
	check(held._back.visible and held._flight >= 1 and not held.is_processing(), "Open without a flight")
	_press(KEY_E)
	_free("Closed without a flight")
	_done()


func test_missing_fields_leave_no_row_and_no_gap() -> void:
	_office()
	_show([_full(4), _row(3, "blocked", {"reason":"checks_failed"})])
	_stand(4)
	_press(KEY_E)
	var tall := held._print.size
	check(_asked_full(), "Asks for the description where the board offers one")
	_tell(FULL)
	check(_value("review") == "Approved" and _value("threads") == "2 unresolved" and _value("changes") == "+120 −34 in 7 files", "Facts in words")
	check(_value("opened").ends_with(" ago by fern") and not _shown("author") and not _shown("branch"), "One line for age and author")
	check(_value("checks") == "5 failed · 1 running · 3 passed" and held.details._failing.text == "Lint\nFrost\nand 3 more", "A few failing checks")
	_press(KEY_E)
	_stand(3)
	_press(KEY_E)
	check(not _asked_full(), "Asks for no more than its host has")
	_tell(_official(FULL))
	check(held._print.size.y < tall.y and not held.details._scroll.visible, "No empty space for a description")
	check(_value("author") == "fern" and _value("branch") == "vents into main" and _shown("author") and _shown("branch"), "Author and branch instead")
	check(not _shown("changes") and not _shown("opened"), "No rows for what is unknown")
	_tell({"url":URL, "reading":true})
	check(_shown("checks") and _value("checks") == "…" and not _shown("author"), "Keeps a place only for what is coming")
	_tell({"url":URL, "failed":true})
	for id: String in held.details.facts:
		check(not _shown(id), "No row for " + id)
	check(held.details.status.text == "Couldn't read everything from GitHub", "One quiet line")
	for pair: Array in [[0, "Just now"], [60, "1 minute ago"], [7300, "2 hours ago"], [3 * 86400, "3 days ago"], [70 * 86400, "2 months ago"], [800 * 86400, "2 years ago"], [-50, "Just now"]]:
		var seconds: float = pair[0]
		var words: String = pair[1]
		check(Details.ago(0, seconds) == words, words)
	_done()


func test_full_card_without_threads_keeps_the_body_and_hides_thread_controls() -> void:
	_office()
	_show([_full(4)])
	_stand(4)
	_press(KEY_E)
	var facts := FULL.duplicate()
	facts.erase("threads")
	_tell(facts)
	check(_asked_full() and held.details._scroll.visible and held.details.body.text == FULL.body, "Plain gh supplies the description")
	check(not _shown("threads") and not held.details._threads_hint.visible, "No unresolved row or shortcut without thread data")
	_press(KEY_T)
	check(not held.details._threads_box.visible, "The shortcut does not switch to an empty thread view")
	_done()


func _frame() -> Array:
	var details := held.details
	details.propagate_notification(Container.NOTIFICATION_SORT_CHILDREN)
	return [held._print.size, held._reach, held._lamp.position, details.title.get_global_rect(), details.status.get_parent_control().get_global_rect()]


func test_details_fill_in_without_moving_the_card_or_its_lines() -> void:
	_office()
	for full: bool in [true, false]:
		var row: Callable = _full if full else _row
		_show([row.call(4, "ready", {"title":"Hedge ".repeat(20).strip_edges()}), row.call(3)])
		for number: int in [4, 3]:
			_stand(number)
			_press(KEY_E)
			var frame := _frame()
			check(held._print.size_2d_override == Vector2i(Details.WIDTH, Details.FULL_HEIGHT if full else Details.FACTS_HEIGHT)
				and held.details.size == Vector2(held._print.size_2d_override), "One size for each kind of card, whatever was held before")
			check(held.details._scroll.visible == full and held.details.status.text == "Reading from GitHub…", "Says that more is coming")
			_tell({"reading":true, "author":"fern"})
			check(_value("checks") == "…" and _shown("checks") and _shown("threads"), "Holds a place for it")
			for step: Dictionary in [{"reading":true, "author":"fern"}, {"url":URL, "failed":true}, FULL if full else _official(FULL)]:
				_tell(step)
				check(_same(_frame(), frame), "#%d keeps its frame, title and hints: %s, %s" % [number, frame, _frame()])
			var size := held._print.size
			_show([row.call(4, "merged"), row.call(3, "merged", {"title":"W".repeat(120)})])
			check(held._print.size == size, "And its size when its title changes")
			_show([_row(4), _row(3)])
			check(held._print.size == size and held.details._scroll.visible == full, "And its shape when the board's offer changes")
			_press(KEY_E)
			_show([row.call(4, "ready", {"title":"Hedge ".repeat(20).strip_edges()}), row.call(3)])
	_done()


func test_the_way_back_ends_the_request_and_turning_round_makes_a_new_one() -> void:
	_office(false)
	_show([_full(4)])
	_stand(4)
	_press(KEY_E)
	held._process(1)
	var first: String = _asked()[-1].id
	_press(KEY_E)
	check(_returned().size() == 1 and _same(_returned()[0].id, first), "Ends its reads as soon as it leaves the hand")
	_tell(FULL, first)
	check(held.visible and held.details.body.text != "Why\n\nIt was dry.", "A late answer changes nothing")
	held._process(0.1)
	_press(KEY_ESCAPE)
	check(_asked().size() == 2 and not _same(_asked()[-1].id, first) and _asked_full(), "Asks again under a new id")
	_tell(FULL, first)
	check(held.details.body.text != "Why\n\nIt was dry.", "Still ignores the old one")
	_tell(FULL)
	check(held.details.body.text == "Why\n\nIt was dry.", "Takes the new one")
	_press(KEY_E)
	held._process(1)
	_free("Landed")
	check(_returned().size() == 2, "Closes each request once")
	_done()


func test_long_words_stay_on_the_card() -> void:
	_office()
	var long := FULL.merged({"body":"A long line about the greenhouse.\n\n".repeat(170), "author":"f".repeat(60), "head":"h".repeat(120)}, true)
	long.checks = {"passed":999, "failed":999, "running":999, "names":["n".repeat(60), "m".repeat(60), "o".repeat(60)]}
	for full: bool in [true, false]:
		var row: Callable = _full if full else _row
		_show([row.call(4, "ready", {"title":"Hedge ".repeat(20).strip_edges()}), row.call(3, "merged", {"title":"W".repeat(120)})])
		for number: int in [4, 3]:
			_stand(number)
			_press(KEY_E)
			_tell(long if full else _official(long))
			var needs := held.details.get_combined_minimum_size()
			check(needs.x <= held.details.size.x and needs.y <= held._print.size_2d_override.y,
				"#%d fits its card: %s in %s" % [number, needs, held._print.size_2d_override])
			_press(KEY_E)
	_done()


func _chord_p() -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_P
	key.ctrl_pressed = true
	key.shift_pressed = true
	key.pressed = true
	root.push_input(key)


func test_ctrl_shift_p_focuses_the_board_navigates_pages_and_steps_held_cards() -> void:
	_office()
	# Every room's PR board approach point is reachable on the navmesh.
	for i in loader.binder.pr_boards.boards.size():
		var b := loader.binder.pr_boards.boards[i]
		check(controls.walk.approach(controls._pr_board_approach(b), b.face().origin), "Reachable approach for board %d" % i)
	# Stand in the lobby and jump straight to the first room's PR board with Ctrl+Shift+P.
	controls.walk.body.global_position = Vector3(0, 0, 1.5)
	_show([_row(4), _row(3, "blocked", {"reason":"checks_failed"}), _row(2, "waiting"), _row(1, "draft")])
	_chord_p()
	for tick in 30:
		controls.advance(0.05)
	check(controls._focused_board == _board() and controls._focused_slot == 0 and controls._aimed == _card(4),
		"Ctrl+Shift+P jumps in front of the board and selects slot 0")
	_press(KEY_RIGHT)
	check(controls._focused_slot == 1 and controls._aimed == _card(3), "Right moves to column 2")
	_press(KEY_DOWN)
	check(controls._focused_slot == 3 and controls._aimed == _card(1), "Down moves down a row")
	_press(KEY_LEFT)
	check(controls._focused_slot == 2 and controls._aimed == _card(2), "Left moves back to column 1")
	_press(KEY_UP)
	check(controls._focused_slot == 0 and controls._aimed == _card(4), "Up moves back to row 1")
	_press(KEY_ENTER)
	check(held.holding and held._card == _card(4), "Enter picks up the focused card")
	var first_id: String = _asked()[-1].id
	_press(KEY_RIGHT)
	check(held.holding and held._card == _card(3) and controls._focused_slot == 1, "Right steps to the next card in hand")
	check(_returned().size() == 1 and _same(_returned()[0].id, first_id) and _asked().size() == 2, "Closes previous card and opens next")
	_press(KEY_E)
	check(not held.holding and controls._focused_board == _board() and controls._focused_slot == 1,
		"Putting back returns to board focus on the stepped card")
	peer.receive({"v":1, "type":"prs.board", "machine_id":"local", "workspace_id":"w1",
		"cards":[_row(4), _row(3)], "more":2, "page":0, "pages":2})
	_press(KEY_PAGEDOWN)
	var watch_room: Dictionary = peer.watches[-1].rooms[0]
	check(_same(watch_room.get("page"), 1), "PageDown turns the focused board to page 2")
	_press(KEY_ESCAPE)
	check(controls._focused_board == null and not settings.visible, "Escape leaves board focus without opening Settings")
	_done()


func test_review_requested_and_unresolved_threads_render_and_toggle_without_resizing() -> void:
	_office()
	var threads := [
		{"path":"src/pump.ts", "line":42, "author":"sage", "body":"Close the valve on timeout.", "comments":3},
		{"path":"README.md", "body":"Document the shortcut."},
	]
	_show([
		_full(4, "waiting", {"reason":"review", "review_requested":true}),
		_row(3, "blocked", {"reason":"checks_failed", "review_requested":true}),
	])
	_stand(4)
	_press(KEY_E)
	check(held.details.state.text == "Review requested", "Review requested wording on waiting card")
	var frame := _frame()
	_tell(FULL.merged({"review_threads":threads}, true))
	check(held.details._threads_box.visible and held.details._threads_heading.text == "UNRESOLVED THREADS (2)",
		"Full card shows unresolved review threads")
	check(_same(_frame(), frame), "Threads keep the full card's frame steady")
	var needs := held.details.get_combined_minimum_size()
	check(needs.x <= held.details.size.x and needs.y <= held._print.size_2d_override.y, "Full card with threads stays within bounds")
	_press(KEY_E)
	_stand(3)
	_press(KEY_E)
	check(held.details.state.text == "Checks failed · Your review", "Blocked review-requested wording")
	var official_frame := _frame()
	_tell(_official(FULL).merged({"review_threads":threads}, true))
	check(not held.details._scroll.visible and held.details._side.visible and held.details._threads_hint.visible,
		"Official card keeps facts visible and offers T toggle")
	_press(KEY_T)
	check(held.details._scroll.visible and not held.details._side.visible and held.details._threads_box.visible,
		"T switches official card to unresolved threads")
	check(_same(_frame(), official_frame), "Toggling threads keeps the card's exact frame")
	_press(KEY_T)
	check(not held.details._scroll.visible and held.details._side.visible, "T returns to facts")
	_press(KEY_E)
	_done()


func test_far_boards_prepare_the_cards_without_moving_or_targeting_them() -> void:
	_office(false)
	_stand(4, 12.0)
	_show([_row(3, "merged"), _row(4), _row(5)])
	check(_card(5)._title.text == "Change 5", "Details are ready before the approach")
	check(_card(3)._stamp.scale == Vector3.ONE and _card(4).position == PrBoard.slot(1)
		and _card(5).position == PrBoard.slot(2), "Distant changes settle immediately")
	check(controls.pointer.targets.all(func(t: Desktop.Target) -> bool: return not t.card), "Skip distant card intersections")
	_stand(5, 3.6)
	check(controls.pointer.targets.any(func(t: Desktop.Target) -> bool: return t.card == _card(5)),
		"Prepare targets just before pickup range")
	check(not _on_card(), "Preparation does not extend pickup range")
	_stand(5)
	check(controls._action_target().card == _card(5), "New card ready to pick up")
	_stand(5, 12.0)
	check(controls.pointer.targets.all(func(t: Desktop.Target) -> bool: return not t.card), "Drop targets after leaving")
	_done()


func test_board_updates_status_in_place_until_you_look_away() -> void:
	_office()
	_stand(3)
	_show([_row(3, "ready"), _row(4), _row(2), _row(1)])
	check(_board().card_at(1) == _card(3) and _card(3)._badge.text == "READY", "Read the fresh status in place")
	_show([_row(2), _row(3), _row(5), _row(4)])
	check(not _card(1) and _board().card_at(3) == _card(5), "A new card takes the vacated slot")
	check(controls._action_target().card == _card(3), "The same PR stays under the pointer")
	controls.walk.eye.rotate_y(PI)
	controls.advance(0.05)
	check(_board().card_at(0) == _card(2) and _board().card_at(3) == _card(4), "Use only the latest order after looking away")
	_stand(2)
	check(controls._action_target().card == _card(2), "Pick targets follow the new order")
	_done()


func test_keyboard_selection_follows_the_pr_when_a_page_shrinks() -> void:
	_office()
	_stand(1)
	_chord_p()
	check(controls._aimed == _card(1), "Start on the last card")
	_show([_row(1), _row(2), _row(3)])
	_press(KEY_ENTER)
	check(held.holding and held._card == _card(1), "Open the same PR even though its slot disappeared")
	_press(KEY_E)
	_show([_row(2), _row(3)])
	_press(KEY_ENTER)
	check(held.holding and held._card == _card(2), "When the PR disappears focus its replacement")
	_done()


func test_reading_an_outer_card_keeps_its_slot_with_the_board_center_offscreen() -> void:
	_office()
	_stand(3, 0.55, 0.4)
	controls.walk.eye.look_at(_board().face() * Vector3(0.85, 0.36, 0))
	controls.advance(0.05)
	check(not controls.walk.eye.is_position_in_frustum(_board().face().origin), "Only part of the board is visible")
	check(controls._action_target().card == _card(3), "Reading the top right card")
	_show([_row(3), _row(4), _row(2), _row(1)])
	check(controls._action_target().card == _card(3), "A refresh keeps the same card under the pointer")
	_done()


func test_pointer_keeps_the_last_card_when_an_earlier_one_closes() -> void:
	_office()
	_stand(1)
	_show([_row(4), _row(2), _row(1)])
	check(_card(1).position == PrBoard.slot(3), "Do not move the last PR into the gap")
	_press(KEY_E)
	check(held.holding and held._card == _card(1), "Still picks up the PR under the pointer")
	_press(KEY_E)
	controls.walk.eye.rotate_y(PI)
	controls.advance(0.05)
	check(_card(1).position == PrBoard.slot(2), "Close the gap after looking away")
	_done()


func test_pointer_keeps_a_surviving_pr_when_the_last_page_disappears() -> void:
	_office()
	peer.receive({"v":1, "type":"prs.board", "machine_id":"local", "workspace_id":"w1",
		"cards":[_row(9)], "more":0, "page":1, "pages":2})
	_stand(9)
	_show([_row(8), _row(7), _row(6), _row(5), _row(4), _row(3), _row(2), _row(9)])
	check(_board().page == 0 and _board().ordered.size() == 8, "Show the live page after the previous one vanished")
	_press(KEY_E)
	check(held.holding and held._card == _card(9), "A page collapse never swaps out the PR under the pointer")
	_done()


func test_keyboard_follows_the_column_past_a_gap_and_tabs_over_empty_slots() -> void:
	_office()
	_stand(2)
	_chord_p()
	_show([_row(4), _row(2), _row(1)])
	_press(KEY_UP)
	check(controls._aimed == _card(4), "Up stays in the left column")
	_press(KEY_TAB)
	check(controls._aimed == _card(2), "Tab skips the empty slot")
	_done()


func _page(rows: Array, number: int) -> void:
	peer.receive({"v":1, "type":"prs.board", "machine_id":"local", "workspace_id":"w1",
		"cards":rows, "more":1 if number == 0 else 0, "page":number, "pages":2})


func _wheel(button: MouseButton) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = Vector2(root.size) / 2
	event.pressed = true
	root.push_input(event)


func _point_at_board(x: float, y: float) -> void:
	controls.walk.eye.look_at(_board().face() * Vector3(x, y, 0.03))
	controls.advance(0.05)


func test_scroll_over_cards_and_empty_felt_without_entering_keyboard_mode() -> void:
	_office()
	_page([_row(4), _row(3)], 0)
	_stand(4, 5.0)
	var before := peer.watches.size()
	_wheel(MOUSE_BUTTON_WHEEL_DOWN)
	check(peer.watches.size() == before, "No remote paging")
	_stand(4)
	_wheel(MOUSE_BUTTON_WHEEL_DOWN)
	check(_same(_watched_room().get("page"), 1), "Wheel advances without a shortcut")
	_page([_row(2)], 1)
	_point_at_board(0.55, -0.28)
	_wheel(MOUSE_BUTTON_WHEEL_UP)
	check(peer.watches.size() == before + 2 and not _watched_room().has("page"), "Empty felt still scrolls back")
	check(not held.holding and not controls._focused_board and not controls.walk.moving, "Stay in free look")
	_done()


func test_brass_buttons_turn_pages_by_click_or_interact() -> void:
	_office()
	_page([_row(4)], 0)
	_stand(4)
	_point_at_board(0.40, -0.555)
	_click()
	check(_same(_watched_room().get("page"), 1), "Click the next button")
	_page([_row(2)], 1)
	_point_at_board(-0.40, -0.555)
	_press(KEY_E)
	check(not _watched_room().has("page") and not controls.walk.moving, "Use the previous button")
	_done()


func test_page_keys_work_over_empty_felt_and_keep_keyboard_focus_optional() -> void:
	_office()
	_page([_row(4)], 0)
	_stand(4)
	_point_at_board(0.55, -0.28)
	_press(KEY_PAGEDOWN)
	check(_same(_watched_room().get("page"), 1), "Page Down works before focusing a card")
	_page([_row(2)], 1)
	_press(KEY_PAGEUP)
	check(not _watched_room().has("page") and not controls._focused_board, "Page Up returns from an almost empty board")
	_done()


func _watched_room() -> Dictionary:
	return peer.watches[-1].rooms[0]


func test_keyboard_frames_the_cabinet_and_restores_the_walking_lens() -> void:
	_office(false)
	_stand(4)
	var eye := controls.walk.eye
	var walking := controls.walk.fov
	_chord_p()
	for tick in 30:
		controls.advance(0.05)
	check(eye.fov < walking - 10, "Bring the titles closer on keyboard focus")
	var prompt := controls.feedback._reticle._action
	var hint := prompt.get_global_rect()
	check(prompt.visible and (hint.position.y > root.size.y * 0.88 or hint.end.y < root.size.y * 0.12), "The prompt clears all four rows")
	for x: int in [-1, 1]:
		for y: int in [-1, 1]:
			var corner := _board().face() * Vector3(x * PrBoard.SIZE.x / 2, y * PrBoard.SIZE.y / 2, 0.1)
			check(eye.is_position_in_frustum(corner), "Keep every corner in reach")
	_press(KEY_ESCAPE)
	for tick in 30:
		controls.advance(0.05)
	check(is_equal_approx(eye.fov, walking), "Restore the configured view")
	_done()


func test_card_sounds_land_with_the_hardware() -> void:
	_office(false)
	_stand(4)
	var sound := controls.feedback
	_press(KEY_E)
	check(sound._streams.has("lift") and sound._click.stream == sound._streams["lift"], "Feel the latch open")
	held._process(1)
	_press(KEY_E)
	check(not sound._streams.has("seat") or sound._click.stream != sound._streams["seat"], "No snap until the return flight ends")
	held._process(1)
	check(sound._streams.has("seat") and sound._click.stream == sound._streams["seat"], "Snap home")
	_show([_row(4, "merged")])
	check(not sound._streams.has("stamp") or sound._click.stream != sound._streams["stamp"], "Wait for impact")
	for tween in tree.get_processed_tweens():
		if tween.is_valid():
			tween.custom_step(0.3)
	check(sound._streams.has("stamp") and sound._click.stream == sound._streams["stamp"], "Strike the brass once")
	_done()


func test_neighbor_refresh_cannot_steal_the_requested_page_edge() -> void:
	_office()
	_page([_row(2), _row(1)], 1)
	_stand(2)
	_chord_p()
	_press(KEY_LEFT)
	peer.receive({"v":1, "type":"prs.board", "machine_id":"local", "workspace_id":"w2", "cards":[_row(7)]})
	_page([_row(5), _row(4), _row(3)], 0)
	controls.advance(0.05)
	check(controls._aimed == _card(3), "Left from page two lands on the last card on page one")
	_done()


func test_turn_never_offers_a_card_still_on_the_reverse() -> void:
	_office(false)
	_page([_row(4), _row(3), _row(2), _row(1)], 0)
	_stand(1)
	_wheel(MOUSE_BUTTON_WHEEL_DOWN)
	_page([_row(8), _row(7), _row(6), _row(5)], 1)
	_board()._turn.custom_step(0.06)
	controls.advance(0.05)
	controls.advance(0.4)
	check(not _card(5).visible and not controls.feedback._reticle._action.visible, "No prompt for hidden ink")
	_click()
	check(not held.holding and _asked().is_empty(), "Do not pick up the reverse through the outgoing card")
	_board().finish_turn()
	_click()
	check(held.holding and held._card == _card(5), "Click the card once visible")
	_done()


func test_status_for_departing_page_keeps_the_requested_edge() -> void:
	_office()
	_page([_row(2), _row(1)], 1)
	_stand(2)
	_chord_p()
	_press(KEY_LEFT)
	_page([_row(2, "blocked"), _row(1)], 1)
	check(loader.binder.pr_boards.awaiting_page(_board()), "Still awaiting the first page")
	_page([_row(5), _row(4), _row(3)], 0)
	controls.advance(0.05)
	check(controls._aimed == _card(3), "Land on the last card after the outgoing status refresh")
	_done()


func test_keyboard_steps_back_if_the_crown_would_be_clipped() -> void:
	_office()
	_stand(4, 0.65)
	_chord_p()
	for tick in 30:
		controls.advance(0.05)
	check(controls._focused_board == _board() and _board().reading_fov(controls.walk.eye) <= controls.walk.eye.fov + 0.1,
		"Use the approach point if the cabinet cannot fit the configured view")
	_done()
