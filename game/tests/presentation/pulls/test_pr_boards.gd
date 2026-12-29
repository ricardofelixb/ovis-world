extends "res://tests/case.gd"

const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")
const PrBoard = preload("res://core/presentation/pr_board.gd")
const Card = preload("res://core/presentation/pr_card.gd")
const Floor = preload("res://worlds/meridian/floor.gd")
const Cutaway = preload("res://worlds/meridian/cutaway.gd")
const Peer = preload("res://tests/interaction/speech-interrupt.gd").Peer
const LONG := "Let the greenhouse vents follow the wind forecast, and close them again before the evening frost arrives in the valley"

var tree := Engine.get_main_loop() as SceneTree
var session := tree.root.get_node("Session") as SessionState
var peer := Peer.new()
var loader := Loader.new()
var boards: Array[PrBoard]
var _saved := [session.link, session.mirror, session.reduced_motion]


func _agent(key: String, machine: String, workspace: String) -> Dictionary:
	return {"key":key, "label":key, "machineId":machine, "workspaceId":workspace, "workspaceLabel":"Garden " + workspace,
		"paneId":key, "terminalId":key, "agentKind":"pi", "freshness":"live", "attention":"idle"}


## Floor 1 is this PC with two workspaces and a vacant room. Floor 2 is West.
func _office(still := true) -> void:
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	session.reduced_motion = still
	tree.root.add_child(loader)
	loader.switch_to(&"meridian")
	loader.binder.seating.configure("")
	var machines := {}
	for id: String in ["local", "west"]:
		machines[id] = {"name":id.capitalize(), "state":"connected", "freshness":"live", "drive":true}
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":machines, "agents":{
		"a":_agent("a", "local", "w1"), "b":_agent("b", "local", "w2"), "c":_agent("c", "west", "w1")}})
	boards = loader.binder.pr_boards.boards


func _done() -> void:
	for tween in _moving():
		tween.kill()
	loader.free()
	session.link = _saved[0]
	session.mirror = _saved[1]
	session.reduced_motion = _saved[2]
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})


func _row(number: int, state := "ready", extra := {}) -> Dictionary:
	return {"id":"%016x" % number, "number":number, "title":"Change %d" % number, "state":state}.merged(extra, true)


func _show(rows: Array, extra := {}, workspace := "w1", machine := "local") -> void:
	peer.receive({"v":1, "type":"prs.board", "machine_id":machine, "workspace_id":workspace, "cards":rows, "more":0}.merged(extra, true))


func _numbers(board: PrBoard) -> Array:
	return board.cards.values().map(func(card: Card) -> int: return card.data.number)


func _paused() -> bool:
	return peer.watches[-1].paused


func _watched() -> Array:
	return peer.watches[-1].rooms


func _ahead() -> Array:
	return peer.watches[-1].get("ahead", [])


func _card(number: int, room := 0) -> Card:
	return boards[room].cards.get("%016x" % number)


func _moving() -> Array[Tween]:
	return tree.get_processed_tweens().filter(func(tween: Tween) -> bool: return tween.is_valid())


## The runner never idles, so step the tweens by hand until each is over.
func _animate() -> void:
	for tween in _moving():
		while tween.custom_step(1):
			pass
		tween.kill()


func test_each_room_shows_its_own_workspace_and_a_vacant_room_stays_empty() -> void:
	_office()
	check(boards.size() == 3, "One board per room")
	check(peer.watches == [{"v":1, "type":"prs.watch", "rooms":[{"machine_id":"local", "workspace_id":"w1"},
		{"machine_id":"local", "workspace_id":"w2"}], "paused":false, "ahead":["west"]}], "Ask once for the occupied rooms on this floor")
	_show([_row(3), _row(1, "blocked")], {"more":5})
	_show([_row(7, "draft")], {}, "w2")
	_show([_row(9)], {}, "w1", "west")
	_show([_row(9)], {}, "", "")
	check(_numbers(boards[0]) == [3, 1] and _numbers(boards[1]) == [7] and boards[2].cards.is_empty(), "Cards by room")
	check(boards[0]._more.text == "+5 more" and boards[1]._more.text == "", "Overflow only where there is some")
	check(boards[2]._note.text == "", "No message on a vacant board")
	_show([])
	check(boards[0].cards.is_empty() and boards[0]._note.text == "" and boards[0]._more.text == "", "No pull requests is an empty board")
	_done()


func test_another_floor_replaces_the_cards_at_once() -> void:
	_office(false)
	_show([_row(3), _row(1)])
	_show([_row(1)])
	_show([_row(7)], {}, "w2")
	loader.binder.travel(2)
	for board in boards:
		check(board.cards.is_empty() and board._face.get_children().all(func(child: Node) -> bool: return not child is Card), "Nothing left of the last floor")
	check(_watched() == [{"machine_id":"west", "workspace_id":"w1"}], "Watch the new floor only")
	_show([_row(3)])
	check(boards[0].cards.is_empty(), "A late board for the last floor is ignored")
	_animate()
	_show([_row(4)], {}, "w1", "west")
	check(_numbers(boards[0]) == [4] and _card(4).position == PrBoard.slot(0) and _moving().is_empty(),
		"The first cards are simply there")
	_done()


func test_the_other_floors_are_asked_for_ahead_while_their_pc_is_connected() -> void:
	_office()
	check(_ahead() == ["west"], "the other floor's PC")
	loader.binder.travel(2)
	check(_watched() == [{"machine_id":"west", "workspace_id":"w1"}] and _ahead() == ["local"], "seen from there")
	loader.binder.travel(1)
	var west: Dictionary = session.mirror.machines.west
	west.state = "unreachable"
	session.mirror.changed.emit()
	check(_ahead().is_empty(), "a PC that is away is left alone")
	_done()


func test_every_look_is_drawn_before_the_boards_fill() -> void:
	_office()
	var looks := Card.looks()
	var shown := {}
	for part: MeshInstance3D in looks.find_children("*", "MeshInstance3D", true, false):
		if part.is_visible():
			shown[part.mesh] = true
	for part: String in ["plate", "edge", "bezel", "stamp", "ready|lit", "draft|lit"]:
		check(shown.has(Card._mesh(part)), part)
	looks.free()
	_done()


func test_nothing_is_asked_while_the_window_is_unfocused_or_the_host_is_away() -> void:
	_office()
	_show([_row(3)])
	session.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(_paused() and _numbers(boards[0]) == [3], "Pause in the background and keep the cards")
	session.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	check(not _paused() and _watched().size() == 2, "Read again on return")
	var lit := _card(3)._title.modulate
	peer.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	check(_paused(), "Pause without a host")
	check(_numbers(boards[0]) == [3] and _card(3)._title.modulate.v < lit.v, "Last cards stay, dimmed")
	var asked := peer.watches.size()
	peer.state = Peer.State.RECONNECTING
	peer.state = Peer.State.READY
	peer.receive({"v":1, "type":"link.state", "state":"connected"})
	check(peer.watches.size() > asked and not _paused(), "A new companion is told again")
	check(_card(3)._title.modulate == lit, "Lit again")
	_done()


func test_a_changed_lamp_stays_put_and_a_new_order_moves_once() -> void:
	_office(false)
	_show([_row(3, "waiting"), _row(2, "waiting"), _row(1, "draft")])
	var card := _card(2)
	var amber := card._lens.mesh
	_show([_row(3, "waiting"), _row(2, "ready"), _row(1, "draft")])
	check(card._lens.mesh != amber and card.position == PrBoard.slot(1) and _moving().is_empty(), "Lamp in place")
	_show([_row(2, "ready"), _row(3, "waiting"), _row(1, "draft")])
	check(_card(2) == card and _moving().size() == 2, "Only the two that swapped move")
	_animate()
	check(_numbers(boards[0]) == [2, 3, 1], "New order")
	for i in 3:
		var number: int = [2, 3, 1][i]
		check(_card(number).position.is_equal_approx(PrBoard.slot(i)), "Settled in slot %d" % i)
	_done()


func _lens(number: int) -> StandardMaterial3D:
	return (_card(number)._lens.mesh as PrimitiveMesh).material


func _glow(number: int) -> float:
	return _lens(number).emission.srgb_to_linear().get_luminance() * _lens(number).emission_energy_multiplier


func test_every_lamp_is_the_same_round_lens_and_green_is_the_brightest() -> void:
	_office()
	_show([_row(4, "ready"), _row(3, "blocked"), _row(2, "waiting"), _row(1, "draft")])
	var round_lens := _card(4)._lens.mesh as SphereMesh
	for number: int in [4, 3, 2, 1]:
		var lens := _card(number)._lens.mesh as SphereMesh
		check(lens and lens.is_hemisphere and lens.radius == round_lens.radius
			and lens.height == round_lens.height, "One lens fills every bezel the same way")
		check(_lens(number).emission_enabled == (number != 1), "Only a draft is off")
		check(_lens(number).emission_energy_multiplier <= 1.0, "No hard glow")
	check(_glow(4) > 2 * _glow(3), "Green and red still differ in greyscale")
	_done()


func test_a_merge_is_stamped_and_then_slides_off() -> void:
	_office(false)
	_show([_row(3), _row(2), _row(1)])
	_show([_row(3, "merged"), _row(2), _row(1)])
	var card := _card(3)
	var stamp := card._stamp
	check(stamp and stamp.scale.x > 1 and card.position == PrBoard.slot(0), "Pressed on where it hangs")
	_animate()
	check(stamp.scale == Vector3.ONE and (stamp.find_children("*", "Label3D", true, false)[0] as Label3D).text == "MERGED", "MERGED")
	_show([_row(2), _row(1)])
	check(not card.is_queued_for_deletion() and _numbers(boards[0]) == [2, 1], "On its way off")
	_animate()
	check(card.is_queued_for_deletion() and _card(2).position.is_equal_approx(PrBoard.slot(0)), "Gone, and the rest close up")
	check(not boards[0].is_processing() and not _card(2).is_processing() and not loader.binder.pr_boards.is_processing(), "Idle costs nothing")
	_done()


func test_reduced_motion_only_changes_the_state() -> void:
	_office()
	_show([_row(3), _row(2)])
	var card := _card(3)
	_show([_row(2), _row(3, "merged"), _row(5)])
	check(card._stamp.scale == Vector3.ONE and card.position == PrBoard.slot(1), "Stamped and moved at once")
	_show([_row(5)])
	check(card.is_queued_for_deletion() and _card(5).position == PrBoard.slot(0), "Removed at once")
	check(_moving().is_empty(), "No animation")
	_done()


func test_failed_reads_dim_the_cards_and_say_what_to_do() -> void:
	_office()
	_show([_row(3), _row(2, "ready", {"stale":true})])
	check(_card(2)._title.modulate.v < _card(3)._title.modulate.v, "Dim one unread card")
	_show([_row(3), _row(2)], {"stale":true, "notice":"gh_signed_out"})
	check(_card(3)._title.modulate == _card(2)._title.modulate and _card(3)._title.modulate.v < 0.7, "Dim the last known cards")
	check(boards[0]._note.text == "Sign in to GitHub on this PC", "What to do")
	_show([], {"stale":true, "notice":"gh_missing"})
	check(boards[0]._note.text == "Install GitHub CLI on this PC", "Missing CLI")
	_show([], {"stale":true})
	check(boards[0]._note.text == PrBoard.UNREADABLE, "A failed read is not an empty board")
	loader.binder.travel(2)
	_show([], {"stale":true, "notice":"gh_signed_out"}, "w1", "west")
	check(boards[0]._note.text == "Sign in to GitHub on West", "Name another PC")
	_show([_row(1)], {}, "w1", "west")
	check(boards[0]._note.text == "", "Quiet once it works")
	_done()


func test_text_fits_its_card() -> void:
	_office()
	var titles := [LONG, "Short", "x".repeat(120), "修复灯笼".repeat(30)]
	var rows := []
	for i in 8:
		rows.append(_row(999999 - i, "ready", {"title":titles[i % 4]}))
	_show(rows, {"more":999})
	for card: Card in boards[0].cards.values():
		var limit := Card.SIZE / 2
		for label: Label3D in [card._title, card._number, card._badge]:
			var box := label.get_aabb()
			check(label.position.x + box.end.x <= limit.x and label.position.y + box.position.y >= -limit.y
				and label.position.y + box.end.y <= limit.y, "Inside the card: " + label.text)
		check(card._title.text.count("\n") <= 1, "Two lines at most")
	check(_card(999999)._title.text.ends_with("…") and _card(999998)._title.text == "Short", "Trim only what is too long")
	var half := PrBoard.SIZE / 2
	for i in 8:
		var at := PrBoard.slot(i)
		check(absf(at.x) + Card.SIZE.x / 2 < half.x and absf(at.y) + Card.SIZE.y / 2 < half.y, "Slot %d on the felt" % i)
	_done()


func test_the_board_leaves_with_the_shell_in_the_overview() -> void:
	_office()
	_show([_row(3)])
	var cutaway := Cutaway.new(loader.binder)
	var camera := tree.root.get_camera_3d()
	cutaway.reveal(camera, 0.5)
	_show([_row(3), _row(2, "merged")], {"pages":2})
	var parts := boards[0].find_children("*", "GeometryInstance3D", true, false)
	check(parts.size() > 12 and parts.all(func(part: GeometryInstance3D) -> bool: return is_equal_approx(part.transparency, 0.5)),
		"Everything fades, including a card that arrives meanwhile")
	cutaway.reveal(camera, 1)
	check(boards.all(func(board: PrBoard) -> bool: return not board.visible), "Nothing floats in the overview")
	cutaway.restore(camera)
	for part: GeometryInstance3D in boards[0].find_children("*", "GeometryInstance3D", true, false):
		check(part.is_visible_in_tree() and is_zero_approx(part.transparency), "Back as it was")
	_done()


func _bounds(node: Node3D) -> AABB:
	var result := AABB()
	for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		var box := part.global_transform * part.get_aabb()
		result = result.merge(box) if result.has_volume() else box
	return result


func test_boards_stand_clear_of_walkways_desks_signs_and_neon() -> void:
	_office()
	var walkable := Floor.new()
	var others: Dictionary[String, AABB] = {}
	for station in loader.binder.stations:
		others[station.slot.name] = _bounds(station.desk)
	for neon in loader.binder.neon_signs:
		others[neon.name] = _bounds(neon)
	for part: String in ["room_sign_1", "room_sign_2", "room_sign_3", "Olive", "BayOlive", "TeamFern", "StudioFern", "LibraryOlive"]:
		var node := loader.world.get_node(part) as Node3D
		others[part] = _bounds(node)
	for i in 3:
		var board := boards[i]
		var bounds := _bounds(board)
		check(is_zero_approx(snappedf(bounds.position.y, 0.001)) and bounds.end.y < 1.8, "Stands on the floor, below eye level plus a hand")
		for id in others:
			# A plant's crown may lean over the frame, but nothing touches it.
			check(not bounds.grow(-0.05).intersects(others[id]), "%s clear of %s" % [board.name, id])
		var footprint := Rect2(bounds.position.x, bounds.position.z, bounds.size.x, bounds.size.z)
		for polygon in walkable.get_polygon_count():
			var corners := walkable.get_polygon(polygon)
			var cell := Rect2(walkable.vertices[corners[0]].x, walkable.vertices[corners[0]].z, 0, 0)
			for corner in corners:
				cell = cell.expand(Vector2(walkable.vertices[corner].x, walkable.vertices[corner].z))
			check(not cell.intersects(footprint), "Nobody walks into %s" % board.name)
		check(board.find_children("*", "CollisionShape3D", true, false).size() == 1, "Solid")
	_done()


func test_cards_show_status_and_review_requested_badges() -> void:
	_office()
	_show([
		_row(6, "waiting", {"reason":"review", "review_requested":true}),
		_row(5, "ready", {"full":true}),
		_row(4, "blocked", {"reason":"checks_failed"}),
		_row(3, "blocked", {"reason":"conflicts"}),
		_row(2, "draft"),
		_row(1, "merged"),
	])
	check(_card(6)._badge.text == "YOUR REVIEW", "Review requested badge")
	check(_card(5)._badge.text == "READY", "A full plain-gh card needs no fork review flag")
	check(_card(4)._badge.text == "CHECKS FAILED", "Checks failed badge")
	check(_card(3)._badge.text == "CONFLICTS", "Conflicts badge")
	check(_card(2)._badge.text == "DRAFT", "Draft badge")
	check(_card(1)._badge.text == "", "Merged card leaves room for the brass stamp")
	_done()


func test_paging_watches_the_selected_page_and_updates_the_footer() -> void:
	_office()
	_show([_row(3), _row(2)], {"more":3, "page":0, "pages":2})
	check(boards[0]._more.text == "1 / 2   +3 more", "First page footer")
	check(loader.binder.pr_boards.page_board(boards[0], 1), "Turn to page 2")
	check(_watched() == [{"machine_id":"local", "workspace_id":"w1", "page":1}, {"machine_id":"local", "workspace_id":"w2"}],
		"Only the paged room carries page > 0")
	_show([_row(1)], {"more":0, "page":1, "pages":2})
	check(boards[0]._more.text == "2 / 2", "Last page footer")
	check(not loader.binder.pr_boards.page_board(boards[0], 1), "No page past the last")
	loader.binder.travel(2)
	check(boards[0].page == 0 and boards[0].pages == 1, "Floor change resets page state")
	_done()


func test_board_ink_fades_before_it_is_culled_but_lamps_stay_visible() -> void:
	_office()
	_show([_row(3, "merged"), _row(2)], {"pages":2})
	for label: Label3D in boards[0].find_children("*", "Label3D", true, false):
		check(label.visibility_range_fade_mode == GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			and label.visibility_range_end_margin > 0 and label.visibility_range_end > 3.2,
			"Fade the board's text on approach: %s" % label.text)
	check(_card(2)._lens.visibility_range_end == 0, "The status lamp carries across the room")
	_done()


func test_review_requests_stand_out_without_changing_the_status_lamp() -> void:
	_office()
	_show([_row(3, "blocked", {"review_requested":true}), _row(2, "blocked")])
	var card := _card(3)
	check(card._badge.pixel_size > _card(2)._badge.pixel_size, "Give YOUR REVIEW more weight")
	check(card._lens.mesh == _card(2)._lens.mesh, "A review request never hides the blocked lamp")
	_show([_row(3, "blocked"), _row(2, "blocked")])
	check(card._badge.pixel_size == _card(2)._badge.pixel_size, "Return to normal once reviewed")
	_done()


func test_page_carousel_turns_in_place_without_washing_out_the_cards() -> void:
	_office(false)
	_show([_row(4), _row(3)], {"page":0, "pages":2, "more":1})
	var old := _card(4)
	_show([_row(2)], {"page":1, "pages":2})
	for tween in _moving():
		tween.custom_step(0.12)
	check(absf(old.rotation.x) > 0.05 and old._plate.transparency == 0, "Outgoing card turns on its spindle at full contrast")
	check(not _card(2).visible, "Fresh ink stays behind the shutter until the turn")
	_animate()
	check(old.is_queued_for_deletion() and _card(2).visible, "Only the current page stays")
	check(_card(2).position.is_equal_approx(PrBoard.slot(0)) and _card(2).rotation.is_zero_approx(), "Incoming card seats squarely")
	_show([_row(4)], {"page":0, "pages":2})
	_show([_row(2)], {"page":1, "pages":2})
	_animate()
	check(_card(2).visible and _card(2).rotation.is_zero_approx(), "Rapid reversal finishes on the requested page")
	_done()


func test_hover_lifts_a_card_and_release_seats_it_without_changing_slots() -> void:
	_office(false)
	_show([_row(3)])
	var card := _card(3)
	var at := card.global_position
	card.aim(true)
	_animate()
	check(card.global_position.distance_to(at) > 0.01, "Lift the plate toward the reader")
	card.aim(false)
	_animate()
	check(card.global_position.is_equal_approx(at), "Seat the plate back on its spindle")
	_done()


func test_merged_cards_fall_into_the_tray_in_their_own_column() -> void:
	_office(false)
	_show([_row(3, "merged")])
	var old := _card(3)
	var at := old.position
	_show([])
	for tween in _moving():
		tween.custom_step(0.32)
	check(is_equal_approx(old.position.x, at.x) and old.position.y < at.y - 0.1, "Retire vertically into the tray")
	_animate()
	check(old.is_queued_for_deletion(), "The tray retains no retired card")
	_done()


func test_cabinet_identifies_the_workspace_and_advertises_page_keys() -> void:
	_office()
	_show([_row(3)], {"page":0,"pages":2,"more":1})
	var text := PackedStringArray()
	for line: Label3D in boards[0].find_children("*", "Label3D", true, false):
		if line.is_visible_in_tree():
			text.append(line.text)
	check("Garden w1" in text, "The plate uses the room name")
	check("PG UP" in text and "PG DN" in text, "Both keyboard controls are visible")
	_done()


func test_looking_away_while_lifted_cannot_sink_the_card_after_a_reorder() -> void:
	_office(false)
	var board := boards[0]
	_show([_row(3), _row(2)])
	board.update_view(null, true)
	var card := _card(3)
	card.aim(true)
	_animate()
	_show([_row(2), _row(3)])
	board.update_view(null, false)
	card.aim(false)
	_animate()
	check(card.position.is_equal_approx(PrBoard.slot(1)), "The new slot still sits on top of the felt")
	_done()
