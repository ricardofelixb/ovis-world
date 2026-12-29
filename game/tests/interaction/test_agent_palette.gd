extends "res://tests/case.gd"

const Palette = preload("res://core/interaction/agent_palette.gd")
const Seating = preload("res://core/presentation/seating.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const Priority = Board.Team.Priority

var tree := Engine.get_main_loop() as SceneTree
var machines := {"m1":{"state":"connected", "name":"Sky"}, "m2":{"state":"connected", "name":"West"}}
var chosen: Array[String] = []


func _agent(machine: String, label: String, workspace: String, extra := {}) -> Dictionary:
	return {"machineId":machine, "workspaceId":workspace.to_lower(), "workspaceLabel":workspace, "label":label,
		"agentKind":"pi", "attention":"idle", "freshness":"live"}.merged(extra, true)


func _roster() -> Dictionary:
	return {
		"rest":_agent("m1", "Rest", "Garden"),
		"busy":_agent("m1", "Busy", "Garden", {"attention":"working"}),
		"gone":_agent("m1", "Gone", "Garden", {"freshness":"away"}),
		"ask":_agent("m1", "Ask", "Garden", {"attention":"approval"}),
		"lead":_agent("m1", "Lead", "Garden"),
		"helper":_agent("m1", "Helper", "Garden", {"helper":true, "parentKey":"lead", "needsYou":true}),
		"stuck":_agent("m2", "Stuck", "Orchard", {"attention":"blocked"}),
		"west":_agent("m2", "Westerly", "Orchard", {"attention":"working"}),
	}


func _floors(seats: Seating) -> Array[Palette.Floor]:
	var floors: Array[Palette.Floor] = []
	for number in range(1, seats.floor_count + 1):
		var info: Dictionary = machines.get(seats.floor_machine(number), {})
		floors.append(Palette.Floor.new(str(info.get("name", "Machine")), PackedStringArray(["", "", ""])))
	return floors


func _mount(agents: Dictionary, reduced := true) -> Palette:
	var seats := Seating.new()
	seats.reconcile(agents, "", Vector2i.ZERO, machines)
	var palette := Palette.new()
	tree.root.add_child(palette)
	palette.chosen.connect(func(key: String) -> void: chosen.append(key))
	palette.open(agents, seats, _floors(seats), false, reduced)
	palette.set_meta(&"seats", seats)
	return palette


func _keys(palette: Palette) -> Array[String]:
	var keys: Array[String] = []
	for row in palette.rows:
		keys.append(row.key if row.has("key") else "#" + str(row.title))
	return keys


func _agent_keys(palette: Palette) -> Array[String]:
	var keys: Array[String] = []
	for key in _keys(palette):
		if not key.begins_with("#"):
			keys.append(key)
	return keys


func _key(code: Key) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = true
	return key


func test_needs_you_first_once_then_floors_by_board_priority() -> void:
	var agents := _roster()
	var palette := _mount(agents)
	var seats: Seating = palette.get_meta(&"seats")
	check(seats.location("rest").x != seats.location("stuck").x, "machines own separate floors")
	var keys := _keys(palette)
	check(keys[0] == "#NEEDS YOU", "needs-you section leads")
	var urgent: Array[String] = _agent_keys(palette).slice(0, 3)
	check(urgent.size() == 3 and "ask" in urgent and "lead" in urgent and "stuck" in urgent,
		"approval, blocked and helper requests across machines need you")
	for i in range(1, urgent.size()):
		var a := seats.location(urgent[i - 1])
		var b := seats.location(urgent[i])
		check(a < b, "needs-you rows follow floor and desk order")
	check(not keys.has("helper"), "helpers are summarized on their lead, never listed")
	for key in keys:
		check(keys.count(key) == 1, "no agent appears twice: " + key)
	var first := "#FLOOR %02d" % seats.location("rest").x
	var sky := keys.find(first)
	check(keys.slice(sky + 1, sky + 3) == ["busy", "rest"], "active before resting like Board.Team")
	check(not keys.has("gone"), "away agents have no desk to go to")
	for i in range(1, palette.rows.size()):
		var a: Dictionary = palette.rows[i - 1]
		var b: Dictionary = palette.rows[i]
		var first_rank: int = a.get("priority", -1)
		var next_rank: int = b.get("priority", -1)
		if first_rank > Priority.INPUT and next_rank >= 0:
			check(first_rank <= next_rank, "floor rows follow Board.Team priority")
	var lead: Dictionary = palette.rows[keys.find("lead")]
	var lead_agent: Dictionary = agents.lead
	var team := Board.Team.new(lead_agent, seats.helpers("lead"), agents)
	var fitted := Palette._fit_detail(lead, 552)
	check(fitted.ends_with(team.summary()) and "NEED YOU" in fitted, "helper summary matches the directory board")
	check(str(lead.label) == Board.agent_label(lead_agent), "safe agent label matches the directory board")
	check(str(palette.rows[sky].machine) == "Sky", "floor header names its machine")
	check(palette.selected == urgent[0], "first needs-you agent is preselected")
	palette.free()


func test_search_filters_by_name_workspace_or_machine_and_hides_empty_floors() -> void:
	var palette := _mount(_roster())
	palette.search.text = "WEST"
	palette.search.text_changed.emit(palette.search.text)
	check(_agent_keys(palette) == ["stuck", "west"],
		"machine name matches every agent on that machine")
	check(_keys(palette).filter(func(k: String) -> bool: return k.begins_with("#FLOOR")).size() == 1,
		"only the matching floor keeps a header")
	palette.search.text = "busy"
	palette.search.text_changed.emit(palette.search.text)
	check(_keys(palette).size() == 2 and _keys(palette)[1] == "busy" and not _keys(palette).has("#NEEDS YOU"),
		"name match hides empty sections")
	check(palette.selected == "busy", "selection clamps to the first match")
	palette.search.text = "orch"
	palette.search.text_changed.emit(palette.search.text)
	check(_keys(palette).has("stuck") and _keys(palette).has("west") and not _keys(palette).has("busy"), "workspace matches")
	palette.search.text = "nothing here"
	palette.search.text_changed.emit(palette.search.text)
	check(palette.rows.is_empty() and palette.selected == "", "no rows and no selection when nothing matches")
	palette.handle(_key(KEY_ENTER))
	check(chosen.is_empty() and palette.visible, "Enter with nothing selected stays open")
	palette.free()


func test_live_roster_keeps_selection_on_the_same_agent_or_clamps() -> void:
	var agents := _roster()
	var palette := _mount(agents)
	var seats: Seating = palette.get_meta(&"seats")
	palette.handle(_key(KEY_DOWN))
	palette.handle(_key(KEY_DOWN))
	var picked := palette.selected
	agents["new"] = _agent("m2", "Newcomer", "Orchard", {"attention":"approval"})
	seats.reconcile(agents, "", Vector2i.ZERO, machines)
	palette.update(agents, seats, _floors(seats), false)
	check(palette.selected == picked and _keys(palette).has("new"), "selection follows its agent through roster changes")
	agents.erase(picked)
	seats.reconcile(agents, "", Vector2i.ZERO, machines)
	palette.update(agents, seats, _floors(seats), false)
	check(palette.selected == _keys(palette)[1], "removed selection clamps to the first selectable row")
	palette.free()


func test_agent_details_update_independently_in_the_open_palette() -> void:
	var agents := {
		"a":_agent("m1", "A", "Garden", {"modelLabel":"Sonnet", "contextPercent":0, "effort":"high", "quota":"1h"}),
		"b":_agent("m1", "B", "Garden", {"quota":"2h"}),
	}
	var palette := _mount(agents)
	var seats: Seating = palette.get_meta(&"seats")
	var keys := _keys(palette)
	check(Palette._fit_detail(palette.rows[keys.find("a")], 552) == "Garden · Sonnet · 0% context · high effort · Quota: 1h",
		"model, zero context, effort and quota belong to the same agent")
	palette.search.text = "garden"
	palette.search.text_changed.emit(palette.search.text)
	palette.handle(_key(KEY_DOWN))
	var selected := palette.selected
	var first: Dictionary = agents.a
	first.quota = "30 min"
	palette.update(agents, seats, _floors(seats), false)
	check(Palette._fit_detail(palette.rows[keys.find("a")], 552).ends_with("Quota: 30 min"), "quota changes live")
	first.erase("quota")
	palette.update(agents, seats, _floors(seats), false)
	check(not "Quota" in Palette._fit_detail(palette.rows[keys.find("a")], 552), "removed quota disappears")
	check(Palette._fit_detail(palette.rows[keys.find("b")], 552) == "Garden · Quota: 2h", "other agent keeps its own reading")
	check(palette.selected == selected and palette.search.has_focus(), "label updates leave selection and focus alone")
	palette.free()


func test_distinct_quotas_fit_beside_long_metadata() -> void:
	var detail := PackedStringArray(["2 HELPERS", "claude-sonnet-4-6", "43% context", "high effort"])
	for width: float in [300.0, 552.0, 600.0]:
		for quota: String in ["5h left", "1h left", "W".repeat(32)]:
			var fitted := Palette._fit_detail({"workspace":"ovis-world", "detail":detail, "quota":quota}, width)
			var label := "Quota: " + quota
			check(fitted.begins_with("ovis-world") and (fitted.ends_with(label) if quota.length() < 32 else "Quota: W" in fitted),
				"short quotas remain distinct, and long quotas keep their label")
			check(ThemeDB.fallback_font.get_string_size(fitted, HORIZONTAL_ALIGNMENT_LEFT, -1, Palette.DETAIL_SIZE).x <= width,
				"fitted detail stays within the row")
			if width == 600.0 and quota == "5h left":
				check(fitted.contains("high effort"), "enough room for the whole effort label")
			check(not fitted.contains("…fort"), "omit optional fields whole if they do not fit")


func test_quota_uses_free_space_beside_a_short_workspace() -> void:
	for quota: String in ["5h window: 10% left", "5h window: 90% left"]:
		var row := {"workspace":"Dev", "detail":PackedStringArray(), "quota":quota}
		check(Palette._fit_detail(row, 308) == "Dev · Quota: " + quota, "do not clip quota when the full text fits")


func test_narrow_palette_leaves_the_whole_list_to_agents() -> void:
	var palette := _mount({
		"a":_agent("m1", "A", "Garden"),
		"b":_agent("m1", "B", "Garden", {"quota":"W".repeat(32)}),
		"c":_agent("m1", "C", "Orchard"),
	})
	palette._shade.set_anchors_preset(Control.PRESET_TOP_LEFT)
	palette._shade.size = Vector2(390, 520)
	palette._layout()
	palette.search.text = "garden"
	palette.search.text_changed.emit(palette.search.text)
	palette.handle(_key(KEY_DOWN))
	check(palette._list.position.y == Palette.HEAD and palette._list.clip_contents, "list starts under the search box")
	check(_agent_keys(palette) == ["a", "b"] and palette.selected == "b" and palette.search.has_focus(),
		"search, arrow navigation and focus survive narrow rows")
	palette.free()


func test_quota_update_keeps_a_manually_scrolled_list() -> void:
	var agents := {}
	for i in 12:
		agents[str(i)] = _agent("m1", "Agent %02d" % i, "Garden")
	var palette := _mount(agents)
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel.pressed = true
	palette.handle(wheel)
	var offset := palette._scroll
	var selected := palette.selected
	check(offset > 0, "wheel scrolled the selected agent out of view")
	var first: Dictionary = agents["0"]
	first.quota = "10 min"
	var seats: Seating = palette.get_meta(&"seats")
	palette.update(agents, seats, _floors(seats), false)
	check(palette._scroll == offset and palette.selected == selected, "quota patch leaves scroll and selection alone")
	palette.free()


func test_arrows_skip_headers_and_enter_chooses() -> void:
	chosen.clear()
	var palette := _mount(_roster())
	var order := _agent_keys(palette)
	check(palette.handle(_key(KEY_UP)) and palette.selected == order[0], "Up clamps at the first agent")
	for i in range(1, order.size()):
		palette.handle(_key(KEY_DOWN))
		check(palette.selected == order[i], "Down reaches %s without stopping on headers" % order[i])
	palette.handle(_key(KEY_DOWN))
	check(palette.selected == order[-1], "Down clamps at the last agent")
	var echo := _key(KEY_ENTER)
	echo.echo = true
	palette.handle(echo)
	check(chosen.is_empty(), "held Enter does not choose")
	check(palette.handle(_key(KEY_ENTER)) and chosen == [order[-1]] and not palette.visible, "Enter closes and chooses")
	check(not palette.handle(_key(KEY_ENTER)), "closed palette ignores input")
	palette.free()


func test_typing_is_left_to_the_search_box() -> void:
	var palette := _mount(_roster())
	var w := _key(KEY_W)
	w.unicode = 119
	check(not palette.handle(w), "letters reach the focused search box")
	check(tree.root.gui_get_focus_owner() == palette.search, "search is focused on open")
	palette.handle(_key(KEY_ESCAPE))
	check(not palette.visible and tree.root.gui_get_focus_owner() == null, "Escape closes and releases focus")
	palette.free()


func test_reduced_motion_entry_and_theme() -> void:
	var palette := _mount(_roster(), true)
	check(palette.offset.y == 0 and palette._shade.modulate.a == 1.0, "reduced motion opens at rest")
	palette.close()
	palette.open({}, Seating.new(), [], false, false)
	check(palette.visible and palette.rows.is_empty(), "opens empty without agents")
	check(palette._entry != null and palette._entry.is_valid(), "full motion animates the entry")
	check(palette._frame.bg_color == UiTheme.INK and palette._frame.border_color == UiTheme.RIM
		and palette._frame.corner_radius_top_left == UiTheme.CORNER_RADIUS, "frame matches the floor directory")
	var focus := palette.search.get_theme_stylebox("focus") as StyleBoxFlat
	check(focus and focus.border_color == UiTheme.BRASS and focus.corner_radius_top_left == 0, "search uses UiTheme")
	check(palette.layer == 4 and palette._shade.theme != null, "drawn over the world with the shared theme")
	palette.free()


func test_open_prefers_current_agent_and_typing_resets_to_top_match() -> void:
	var agents := _roster()
	var seats := Seating.new()
	seats.reconcile(agents, "", Vector2i.ZERO, machines)
	var palette := Palette.new()
	tree.root.add_child(palette)
	var floors := _floors(seats)
	palette.open(agents, seats, floors, false, true, "west")
	check(palette.selected == "west", "opening with a current agent highlights that agent")
	palette.search.text = "orch"
	palette.search.text_changed.emit(palette.search.text)
	check(palette.selected == _agent_keys(palette)[0], "typing selects the top search match")
	palette.close()
	palette.open(agents, seats, floors, false, true, "missing")
	check(palette.selected == _agent_keys(palette)[0], "unknown preferred agent falls back to the top row")
	palette.free()


func test_floor_rows_sort_by_workspace_then_priority() -> void:
	var agents := {
		"z_idle":_agent("m1", "ZIdle", "Zebra", {"attention":"idle"}),
		"z_busy":_agent("m1", "ZBusy", "Zebra", {"attention":"working"}),
		"a_idle":_agent("m1", "AIdle", "Alpha", {"attention":"idle"}),
		"a_busy":_agent("m1", "ABusy", "Alpha", {"attention":"working"}),
		"no_ws":_agent("m1", "Blank", "", {"attention":"working", "workspaceId":"", "workspaceLabel":""}),
	}
	var palette := _mount(agents)
	check(_agent_keys(palette) == ["a_busy", "a_idle", "z_busy", "z_idle", "no_ws"],
		"agents on a floor sort by workspace name, then priority inside each workspace, with blank workspaces last")
	palette.free()
