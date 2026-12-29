extends "res://tests/case.gd"

const Seating = preload("res://core/presentation/seating.gd")


func _roster(count: int) -> Dictionary:
	var agents := {}
	for i in count:
		var machine := "pc%d" % (floori(i / 4.0) % 2)
		var key := "conv:%s:%03d" % [machine, i]
		agents[key] = {"machineId": machine, "workspaceId": str(floori(i / 8.0)), "label": "Same"}
	return agents


func test_twelve_desks_per_floor_for_one_machine_only() -> void:
	var seats := Seating.new()
	for count: int in [0, 1, 12, 13, 24, 25, 29]:
		var agents := _roster(count)
		seats.reconcile(agents)
		check(seats.floor_count == 1 + int(count > 4) + int(count > 24) + int(count > 28), "floors for %d leads" % count)
		var remaining := agents.keys()
		var seen_machines := {}
		var last_machine := ""
		for floor_number in range(1, seats.floor_count + 1):
			var floor_machine := seats.floor_machine(floor_number)
			if floor_machine != last_machine:
				check(not seen_machines.has(floor_machine), "machine floors stay contiguous")
				seen_machines[floor_machine] = true
				last_machine = floor_machine
			for desk in range(1, 13):
				var key := seats.occupant(floor_number, desk)
				if not key.is_empty():
					check(remaining.has(key), "one desk per lead")
					check(str(agents[key].machineId) == floor_machine, "exclusive floor and overflow")
					check(seats.location(key) == Vector2i(floor_number, desk), "address round trip")
					remaining.erase(key)
		check(remaining.is_empty(), "every lead seated")
	check(seats.location("missing") == Vector2i.ZERO, "no address for unknown agent")
	check(seats.occupant(1, 13) == "" and seats.occupant(2, 0) == "", "desks never wrap")
	check(seats.occupant(0, 1) == "" and seats.occupant(5, 1) == "", "no such floor")


func test_one_workspace_uses_twelve_desks_and_seven_couches_before_overflow() -> void:
	for incremental: bool in [false, true]:
		var seats := Seating.new()
		var agents := {}
		for i in range(1, 21):
			agents["lead%02d" % i] = _lead("pc", "studio")
			if incremental:
				seats.reconcile(agents)
				check(seats.floor_count == (1 if i < 20 else 2), "floor count after join %d" % i)
		seats.reconcile(agents)
		for i in range(1, 20):
			check(seats.occupant(1, i) == "lead%02d" % i, "first-floor seat %d" % i)
		check(seats.floor_count == 2 and seats.location("lead20") == Vector2i(2, 1), "only lead 20 opens a floor")


func test_returning_lead_does_not_reopen_a_floor_when_a_couch_is_free() -> void:
	for pinned: String in ["", "remote"]:
		var seats := Seating.new()
		var agents := {"remote": _lead("remote", "office")}
		for i in range(1, 21):
			agents["lead%02d" % i] = _lead("pc", "studio")
		seats.reconcile(agents)
		agents.erase("lead13")
		agents.erase("lead14")
		agents.erase("lead20")
		seats.reconcile(agents)
		var remote_desk := Vector2i(2, 1)
		check(seats.floor_count == 2 and seats.location("remote") == remote_desk, "extra floor closes")
		agents["lead20"] = _lead("pc", "studio")
		agents["lead21"] = _lead("pc", "studio")
		seats.reconcile(agents, "", Vector2i.ZERO, {}, pinned)
		check(seats.location("lead20") == Vector2i(1, 13)
			and seats.location("lead21") == Vector2i(1, 14), "couches beat desks on a closed floor for returning and new leads")
		check(seats.floor_count == 2 and seats.location("remote") == remote_desk,
			"returning overflow leaves the other machine's terminal in place, including while it is pinned")


func test_lounge_shares_capacity_with_breaks_without_promoting_on_churn() -> void:
	var seats := Seating.new()
	var agents := {"b": _lead("pc", "b"), "c": _lead("pc", "c"), "remote": _lead("other", "a")}
	for i in 4:
		agents["a%d" % i] = _lead("pc", "a")
	seats.reconcile(agents)
	var floor_number := seats.location("a0").x
	check(seats.move_lead("a0", 13), "manual break uses the first couch")
	agents["a4"] = _lead("pc", "a")
	seats.reconcile(agents)
	check(seats.location("a4") == Vector2i(floor_number, 1), "existing desk beats an empty couch")
	for i in range(5, 11):
		agents["a%d" % i] = _lead("pc", "a")
		agents["helper"] = {"machineId":"pc", "parentKey":"a5", "helper":true}
		seats.reconcile(agents)
		check(seats.location("a%d" % i) == Vector2i(floor_number, 9 + i), "use this workspace's lounge")
	check(seats.location("helper") == Vector2i(floor_number, 14), "helper shares the laptop")
	check(seats.occupant(floor_number, 13) == "a0" and seats.floor_count == 2, "no eviction or cross-machine spill")
	agents["a11"] = _lead("pc", "a")
	seats.reconcile(agents)
	check(seats.location("a11") == Vector2i(floor_number + 1, 1), "the manual break counts toward capacity")
	agents.erase("a2")
	agents.erase("a5")
	agents.erase("helper")
	seats.reconcile(agents)
	check(seats.location("a11") == Vector2i(floor_number, 3), "ordinary desk packing still works")
	check(seats.occupant(floor_number, 14).is_empty() and seats.occupant(floor_number, 15) == "a6", "do not promote or shift lounge occupants")
	agents["a12"] = _lead("pc", "a")
	agents["d"] = _lead("pc", "d")
	seats.reconcile(agents)
	check(seats.location("a12") == Vector2i(floor_number, 14), "reuse the free couch")
	check(seats.location("d") == Vector2i(floor_number + 1, 1), "an unrelated workspace needs its own room")
	check(seats.floor_machine(seats.location("remote").x) == "other", "the other machine keeps its floor")
	agents.erase("a1")
	var requested := Vector2i(floor_number, 2)
	seats.reconcile(agents, "a12", requested)
	check(seats.location("a12") == requested, "honor an explicit hire receipt for a lead already in the lounge")
	check(seats.occupant(floor_number, 13) == "a0" and seats.occupant(floor_number, 14).is_empty(), "release only the hired lead's couch")


func test_helpers_share_the_top_reachable_desk_even_with_broken_parent_links() -> void:
	var agents := {
		"top": {"machineId": "pc", "workspaceId": "a", "parentKey": null},
		"middle": {"machineId": "pc", "workspaceId": "b", "parentKey": "top"},
		"bottom": {"machineId": "pc", "parentKey": "middle"},
		"remote": {"machineId": "other", "parentKey": "top"},
		"orphan": {"machineId": "pc", "helper": true, "parentKey": "missing"},
		"self": {"machineId": "pc", "parentKey": "self"},
		"cycle-b": {"machineId": "pc", "parentKey": "cycle-a"},
		"cycle-a": {"machineId": "pc", "parentKey": "cycle-b"},
		"branch": {"machineId": "pc", "parentKey": "cycle-b"},
	}
	var before := agents.duplicate(true)
	var seats := Seating.new()
	seats.reconcile(agents)
	check(agents == before, "display grouping does not change the mirror")
	for lead: String in ["top", "remote", "orphan", "self", "cycle-a"]:
		var address := seats.location(lead)
		check(seats.lead_for(lead) == lead and seats.occupant(address.x, address.y) == lead, lead)
	check(seats.helpers("top") == ["bottom", "middle"], "flatten helpers across workspaces")
	check(seats.helpers("cycle-a") == ["branch", "cycle-b"], "one deterministic lead per cycle")
	check(seats.lead_for("bottom") == "top" and seats.location("bottom") == seats.location("top"), "shared address")
	var occupied := 0
	for floor_number in range(1, seats.floor_count + 1):
		for desk in range(1, 13):
			if not seats.occupant(floor_number, desk).is_empty():
				occupied += 1
	check(seats.helpers("middle").is_empty() and occupied == 5, "helpers take no desks")
	check(seats.lead_for("missing") == "" and seats.helpers("missing").is_empty(), "unknown key")
	agents.erase("top")
	seats.reconcile(agents)
	check(seats.helpers("top").is_empty() and seats.helpers("middle") == ["bottom"], "promote orphan")


func test_herdr_helpers_with_colliding_pane_ids_stay_on_their_machine() -> void:
	var seats := Seating.new()
	seats.reconcile({
		"conv:local:t7": {"machineId": "local", "workspaceId": "garden"},
		"conv:rohan:t7": {"machineId": "rohan", "workspaceId": "garden"},
		"conv:rohan:t8": {"machineId": "rohan", "workspaceId": "garden", "parentKey": "conv:rohan:t7"},
		"conv:rohan:t9": {"machineId": "rohan", "workspaceId": "garden", "parentKey": "conv:rohan:t8"},
	})
	var local := seats.location("conv:local:t7")
	var remote := seats.location("conv:rohan:t7")
	check(local.x != remote.x, "equal space and pane IDs do not share a floor across machines")
	check(seats.floor_machine(remote.x) == "rohan", "remote lead rests on its own floor")
	check(seats.location("conv:rohan:t9") == remote, "nested helper shares the remote lead's desk")
	check(seats.helpers("conv:local:t7").is_empty(), "the local lead gets no remote helpers")


func test_churn_fills_holes_without_moving_survivors_on_the_same_floor() -> void:
	var seats := Seating.new()
	var agents := _roster(12)
	seats.reconcile(agents)
	var survivor := seats.occupant(1, 5)
	var removed := seats.occupant(1, 1)
	var replacement: Dictionary = agents[removed]
	agents.erase(removed)
	var moved: Dictionary = agents[survivor]
	moved.merge({"paneId": "new", "label": "Renamed", "attention": "done", "finishSeen": true}, true)
	var before: Dictionary[String, Vector2i] = {}
	for key: String in agents:
		before[key] = seats.location(key)
	seats.reconcile(agents)
	check(seats.occupant(1, 1) == "" and seats.location(removed) == Vector2i.ZERO, "release desk")
	for key: String in agents:
		check(seats.location(key) == before[key], "a free desk or pane move does not reshuffle its floor")
	agents["aaa"] = replacement
	seats.reconcile(agents)
	check(seats.occupant(1, 1) == "aaa", "new colleague fills the first vacancy")
	check(seats.occupant(1, 5) == survivor, "insertion does not reshuffle")
	agents = _roster(240)
	seats.reconcile(agents)
	var last := seats.occupant(20, 12)
	seats.reconcile({last: agents[last]})
	check(seats.floor_count == 1 and seats.occupant(1, 12) == last, "drop empty floors while keeping desk slot")
	seats.reconcile({})
	check(seats.floor_count == 1 and seats.occupant(1, 1) == "", "empty office")


func test_empty_gap_floors_are_reclaimed_while_surviving_desks_stay_in_place() -> void:
	var seats := Seating.new()
	var agents := {}
	for i in 10:
		agents[str(i)] = {"machineId": "pc", "workspaceId": str(i)}
	seats.reconcile(agents)
	var lead := seats.occupant(4, 1)
	var remaining := {lead: agents[lead]}
	seats.reconcile(remaining)
	check(seats.floor_count == 1 and seats.location(lead) == Vector2i(1, 1), "closing earlier floors drops empty gaps")
	remaining["colleague"] = agents[lead]
	remaining["new"] = {"machineId": "pc", "workspaceId": "new"}
	seats.reconcile(remaining)
	check(seats.occupant(1, 5) == "new", "a new project takes the next vacant room on the floor")
	check(seats.occupant(1, 1) == lead and seats.occupant(1, 2) == "colleague", "join without eviction")
	remaining.erase(lead)
	seats.reconcile(remaining)
	check(seats.floor_count == 1 and seats.occupant(1, 2) == "colleague", "partly occupied floor remains")
	remaining.erase("colleague")
	seats.reconcile(remaining)
	check(seats.floor_count == 1 and seats.occupant(1, 5) == "new", "single surviving project keeps its room")


func test_rooms_are_dedicated_to_one_machine_and_workspace_until_vacant() -> void:
	var seats := Seating.new()
	var agents := {
		"a": {"machineId": "one", "workspaceId": "shared"},
		"b": {"machineId": "two", "workspaceId": "shared"},
		"c": {"machineId": "one"},
		"d": {"machineId": "one", "workspaceId": "shared"},
		"e": {"machineId": "two", "workspaceId": "shared"},
	}
	seats.reconcile(agents)
	check(seats.occupant(1, 1) == "a" and seats.occupant(1, 2) == "d", "same workspace")
	check(seats.occupant(2, 1) == "b" and seats.occupant(2, 2) == "e", "other machine")
	check(seats.occupant(1, 5) == "c", "missing workspace can use its own room")
	for i in 4:
		agents["late%d" % i] = {"machineId": "one"}
	seats.reconcile(agents)
	check(seats.occupant(1, 8) == "late2", "fill the existing room first")
	check(seats.occupant(1, 9) == "late3", "fifth member expands to a dedicated room")
	agents["a"] = {"machineId": "one", "workspaceId": "moved"}
	agents["other"] = {"machineId": "two", "workspaceId": ""}
	seats.reconcile(agents)
	check(seats.occupant(1, 2) == "d" and seats.occupant(1, 1) == "", "partial room stays dedicated")
	check(seats.occupant(2, 1) == "a", "workspace change moves onto machine overflow floor right after floor 1")
	check(seats.occupant(3, 5) == "other", "default group is machine-local")
	agents.erase("d")
	agents["z"] = {"machineId": "one", "workspaceId": "fresh"}
	seats.reconcile(agents)
	check(seats.occupant(1, 1) == "z", "reuse a completely vacated room")


func test_reconnect_restores_available_desks_but_never_evicts_a_live_occupant() -> void:
	var seats := Seating.new()
	var agents := _roster(12)
	seats.reconcile(agents)
	var first := seats.occupant(1, 1)
	var second := seats.occupant(1, 2)
	var away: Dictionary = agents[first]
	var stale: Dictionary = agents[second]
	away.freshness = "away"
	stale.freshness = "stale"
	seats.reconcile(agents)
	check(seats.location(first) == Vector2i.ZERO and seats.location(second) == Vector2i.ZERO, "only live rows occupy desks")
	agents["new"] = {"machineId": away.machineId, "workspaceId": away.workspaceId}
	seats.reconcile(agents)
	check(seats.occupant(1, 1) == "new", "free while unavailable")
	away.freshness = "live"
	stale.freshness = "live"
	seats.reconcile(agents)
	check(seats.occupant(1, 1) == "new" and seats.occupant(1, 2) == second, "restore only unclaimed desks")
	check(seats.location(first) == Vector2i(1, 9), "returning lead takes a compatible overflow room")
	seats.reconcile({})
	seats.reconcile(agents)
	check(seats.occupant(1, 1) == "new" and seats.location(first) == Vector2i(1, 9), "rebuild after a gap")


func test_a_reused_desk_belongs_to_the_latest_occupant_after_a_drop() -> void:
	var seats := Seating.new()
	var project := {"machineId": "one", "workspaceId": "shared"}
	seats.reconcile({"a": project})
	seats.reconcile({"b": project})
	seats.reconcile({})
	seats.reconcile({"a": project, "b": project})
	check(seats.occupant(1, 1) == "b", "old preferences cannot reclaim a reused desk")


func test_restart_preserves_late_projects_and_hashed_pane_preferences() -> void:
	var path := "user://seating-%s.json" % OS.get_process_id()
	var seats := Seating.new()
	seats.configure(path)
	var project := {"machineId": "pc:one", "workspaceId": "private", "label": "Mutable",
		"paneId": "pane", "target": {"binding": "confidential"}, "keyKind": "conv"}
	var slow := "conv:pc:one:slow"
	var fast := "conv:pc:two:fast"
	var peer := "conv:pc:one:peer"
	var pi_pane := "selection:pc:one:old-hmac"
	var term_pane := "term:pc:one:term-pane"
	var agents := {slow: project}
	seats.reconcile(agents)
	agents[fast] = {"machineId": "pc:two", "workspaceId": "private"}
	agents[peer] = project
	agents[term_pane] = {"machineId": "pc:one", "workspaceId": "private", "paneId": "term-pane", "keyKind": "term"}
	seats.reconcile(agents)
	agents[pi_pane] = project.merged({"paneId": "pi-pane"}, true)
	seats.reconcile(agents)
	var term_desk := seats.location(term_pane)
	var pi_desk := seats.location(pi_pane)
	check(term_desk == Vector2i(1, 3) and pi_desk == Vector2i(1, 4), "term sits at desk 3 before pi at desk 4")
	var saved := FileAccess.get_file_as_string(path)
	check(not saved.is_empty(), "write stable preferences")
	for raw: String in ["pc:", "slow", "peer", "fast", "private", "Mutable", "pane", "pi-pane", "term-pane", "confidential"]:
		check(not saved.contains(raw), "no raw mirror fields: " + raw)
	var no_pane := {"machineId": "pc:one", "workspaceId": "private", "label": "Mutable", "keyKind": "conv"}
	for key: String in ["selection:pc:one:opaque", "term:pc:one:nopane", "conv:pc:one: ", "conv:other:id", "unknown"]:
		agents[key] = no_pane
	seats.reconcile(agents)
	check(FileAccess.get_file_as_string(path) == saved, "rows without a valid conv id or paneId never persist")
	var restart := Seating.new()
	restart.configure(path)
	var returning := {fast: agents[fast], "conv:pc:two:new": {"machineId": "pc:two", "workspaceId": "new"}}
	restart.reconcile(returning)
	check(restart.location(fast) == Vector2i(1, 1) and restart.floor_count == 1, "no empty gap floor before slower machine reports")
	project.label = "Renamed"
	project.paneId = "moved"
	returning[peer] = project
	restart.reconcile(returning)
	returning[slow] = project
	var pi_restarted := "selection:pc:one:brand-new-hmac"
	returning[pi_restarted] = {"machineId": "pc:one", "workspaceId": "private", "label": "PiRenamed",
		"paneId": "pi-pane", "target": {"binding": "other"}, "keyKind": "conv"}
	returning[term_pane] = {"machineId": "pc:one", "workspaceId": "private", "paneId": "term-pane", "keyKind": "term"}
	restart.reconcile(returning)
	check(restart.location(peer) == Vector2i(1, 2), "restore by conversation, not mutable fields")
	check(restart.location(slow) == Vector2i(1, 1), "late roster retains its original desk")
	check(restart.location(pi_restarted) == pi_desk, "selection pane restores exact desk even with a new selection hash")
	check(restart.location(term_pane) == term_desk, "term pane restores exact desk across restart")
	check(restart.location(fast) == Vector2i(2, 1), "earlier machine returns to floor 1 and shifts pc:two back to floor 2")
	check(restart.location("conv:pc:two:new") == Vector2i(2, 5), "new project did not take the slow room")
	DirAccess.remove_absolute(path)


func test_multiple_anonymous_selection_panes_restore_exact_desks_across_restart() -> void:
	var path := "user://seating-selection-panes-%s.json" % OS.get_process_id()
	var seats := Seating.new()
	seats.configure(path)
	var live := {"state": "connected"}
	var machines := {"pc-secret": live}
	var base := {"machineId": "pc-secret", "workspaceId": "ws-secret", "label": "PiSecret",
		"target": {"binding": "bind-secret"}, "keyKind": "conv"}
	# Seat in non-alphabetical paneId order: pane-c -> desk 1, pane-a -> desk 2, pane-b -> desk 3.
	var agents := {"selection:pc-secret:run1-c": base.merged({"paneId": "pane-c"}, true)}
	seats.reconcile(agents, "", Vector2i.ZERO, machines)
	agents["selection:pc-secret:run1-a"] = base.merged({"paneId": "pane-a"}, true)
	seats.reconcile(agents, "", Vector2i.ZERO, machines)
	agents["selection:pc-secret:run1-b"] = base.merged({"paneId": "pane-b"}, true)
	seats.reconcile(agents, "", Vector2i.ZERO, machines)
	check(seats.location("selection:pc-secret:run1-c") == Vector2i(1, 1), "pane-c starts at desk 1")
	check(seats.location("selection:pc-secret:run1-a") == Vector2i(1, 2), "pane-a starts at desk 2")
	check(seats.location("selection:pc-secret:run1-b") == Vector2i(1, 3), "pane-b starts at desk 3")
	var saved := FileAccess.get_file_as_string(path)
	check(not saved.is_empty(), "selection pane seats saved")
	for raw: String in ["pc-secret", "ws-secret", "PiSecret", "bind-secret", "pane-a", "pane-b", "pane-c", "run1-"]:
		check(not saved.contains(raw), "no raw fields in seating.json: " + raw)
	var parsed: Dictionary = JSON.parse_string(saved)
	var active: Dictionary = parsed.get("active", {})
	check(active.size() == 3, "three hashed pane seats persisted")
	for digest: String in active:
		check(digest.length() == 64 and ("0x" + digest).is_valid_hex_number(true), "hashed active key")
	var restart := Seating.new()
	restart.configure(path)
	# Restart with completely different random selection hashes in reversed order.
	var returning := {
		"selection:pc-secret:999-a": base.merged({"paneId": "pane-a"}, true),
		"selection:pc-secret:555-b": base.merged({"paneId": "pane-b"}, true),
		"selection:pc-secret:111-c": base.merged({"paneId": "pane-c"}, true),
	}
	restart.reconcile(returning, "", Vector2i.ZERO, machines)
	check(restart.location("selection:pc-secret:111-c") == Vector2i(1, 1), "pane-c restores to desk 1")
	check(restart.location("selection:pc-secret:999-a") == Vector2i(1, 2), "pane-a restores to desk 2")
	check(restart.location("selection:pc-secret:555-b") == Vector2i(1, 3), "pane-b restores to desk 3")
	DirAccess.remove_absolute(path)


func test_anonymous_selection_panes_sort_deterministically_without_saved_seating() -> void:
	var base := {"machineId": "pc", "workspaceId": "ws", "keyKind": "conv"}
	var first := Seating.new()
	first.reconcile({
		"selection:pc:zzz": base.merged({"paneId": "pane-1"}, true),
		"selection:pc:mmm": base.merged({"paneId": "pane-2"}, true),
		"selection:pc:aaa": base.merged({"paneId": "pane-3"}, true),
	})
	var second := Seating.new()
	second.reconcile({
		"selection:pc:555": base.merged({"paneId": "pane-1"}, true),
		"selection:pc:999": base.merged({"paneId": "pane-2"}, true),
		"selection:pc:111": base.merged({"paneId": "pane-3"}, true),
	})
	check(first.location("selection:pc:zzz") == Vector2i(1, 1) and second.location("selection:pc:555") == Vector2i(1, 1), "pane-1 gets desk 1 regardless of random selection hash")
	check(first.location("selection:pc:mmm") == Vector2i(1, 2) and second.location("selection:pc:999") == Vector2i(1, 2), "pane-2 gets desk 2 regardless of random selection hash")
	check(first.location("selection:pc:aaa") == Vector2i(1, 3) and second.location("selection:pc:111") == Vector2i(1, 3), "pane-3 gets desk 3 regardless of random selection hash")


func test_ambiguous_identity_fields_never_produce_a_saved_preference() -> void:
	var path := "user://seating-identity-%s.json" % OS.get_process_id()
	var seats := Seating.new()
	seats.configure(path)
	var agents := {
		"conv:pc:one": {"machineId": null, "paneId": "pane-null-machine"},
		"conv:pc:two": {"machineId": "pc", "keyKind": "term"},
		"conv:pc:three": {"machineId": "pc", "key": "selection:pc:anonymous", "paneId": "pane-mismatched-key"},
		"selection:pc:anonymous": {"machineId": "pc", "keyKind": "conv", "label": "conv:pc:one"},
		"selection:pc:blank-pane": {"machineId": "pc", "keyKind": "conv", "paneId": "   "},
		"term:pc:non-string-pane": {"machineId": "pc", "keyKind": "term", "paneId": 42},
	}
	seats.reconcile(agents)
	check(not FileAccess.file_exists(path), "no durable identity to store")
	for key: String in agents:
		check(seats.location(key) != Vector2i.ZERO, "session-only seating for " + key)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


func test_partial_restart_does_not_overwrite_a_high_floor_preference() -> void:
	var path := "user://seating-high-%s.json" % OS.get_process_id()
	var seats := Seating.new()
	var agents := _roster(60)
	seats.configure(path)
	seats.reconcile(agents)
	var first := seats.occupant(5, 1)
	var restart := Seating.new()
	restart.configure(path)
	restart.reconcile({first: agents[first]})
	check(restart.floor_count <= 3 and restart.location(first) != Vector2i.ZERO, "temporary compact seat")
	restart.reconcile(agents)
	var restored := true
	for key: String in agents:
		restored = restored and restart.location(key) == seats.location(key)
	check(restored, "recover every preferred address when the slower machines arrive")
	DirAccess.remove_absolute(path)


func test_temporary_desk_stays_put_until_its_saved_floor_is_reachable() -> void:
	var path := "user://seating-deferred-%s.json" % OS.get_process_id()
	var agents := {}
	for i in 60:
		agents["conv:pc:%03d" % i] = {"machineId": "pc", "workspaceId": str(i)}
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile(agents)
	var lead := "conv:pc:059"
	check(seats.location(lead) == Vector2i(20, 9), "last project on floor twenty")
	var restart := Seating.new()
	restart.configure(path)
	var partial := {lead: agents[lead]}
	restart.reconcile(partial)
	var temporary := restart.location(lead)
	check(temporary == Vector2i(1, 1), "compact startup seat without empty gap floors")
	partial["conv:pc:001"] = agents["conv:pc:001"]
	restart.reconcile(partial)
	check(restart.location(lead) == temporary, "earlier arrival cannot move the live lead")
	restart.reconcile(agents)
	check(restart.location(lead) == seats.location(lead), "intermediate snapshots retain the deferred preference")
	DirAccess.remove_absolute(path)


func test_idle_machine_addresses_survive_joins_removals_and_restart() -> void:
	var path := "user://floor-%s.json" % OS.get_process_id()
	var seats := Seating.new()
	seats.configure(path)
	var live := {"state":"connected", "freshness":"live", "drive":false}
	var machines := {"zenith":live, "beta":live, "away":{"state":"offline"}}
	seats.reconcile({}, "", Vector2i.ZERO, machines)
	check(seats.floor_count == 2 and seats.floor_machine(1) == "beta", "sorted idle floors without drive")
	machines["alpha"] = live
	seats.reconcile({}, "", Vector2i.ZERO, machines)
	check(seats.floor_machine(2) == "zenith" and seats.floor_machine(3) == "alpha", "no renumber on join")
	var saved := FileAccess.get_file_as_string(path)
	check(not saved.is_empty() and not saved.contains("zenith") and not saved.contains("alpha"), "no raw machine ids")
	var restart := Seating.new()
	restart.configure(path)
	restart.reconcile({}, "", Vector2i.ZERO, machines)
	check(restart.floor_machine(3) == "alpha", "idle addresses restored")
	machines.erase("zenith")
	restart.reconcile({}, "", Vector2i.ZERO, machines)
	check(restart.floor_count == 2 and restart.floor_machine(1) == "beta" and restart.floor_machine(2) == "alpha", "departed machine leaves no empty gap floor")
	var agents := {"first":{"machineId":"alpha", "workspaceId":"studio"}}
	restart.reconcile(agents, "", Vector2i.ZERO, machines)
	check(restart.occupant(2, 1) == "first", "use alpha floor without gap")
	machines.zenith = live
	restart.reconcile(agents, "", Vector2i.ZERO, machines)
	check(restart.floor_machine(2) == "zenith" and restart.occupant(3, 1) == "first", "reconnect restores machine order")
	restart.reconcile({})
	check(restart.floor_count == 1 and restart.floor_machine(1) == "", "empty building has no authority")
	DirAccess.remove_absolute(path)


func test_rejoining_machine_cannot_displace_an_idle_replacement() -> void:
	var seats := Seating.new()
	var live := {"state":"connected"}
	seats.reconcile({}, "", Vector2i.ZERO, {"a":live})
	seats.reconcile({}, "", Vector2i.ZERO, {"z":live})
	seats.reconcile({}, "", Vector2i.ZERO, {"a":live, "z":live})
	check(seats.floor_machine(1) == "z" and seats.floor_machine(2) == "a", "idle survivor takes priority over old home")
	check(seats.floor_machine(0).is_empty() and seats.floor_machine(3).is_empty(), "no authority outside building")


func test_reused_idle_floor_belongs_to_latest_owner_after_restart() -> void:
	var path := "user://reused-%s.json" % OS.get_process_id()
	var seats := Seating.new()
	seats.configure(path)
	var live := {"state":"connected"}
	seats.reconcile({}, "", Vector2i.ZERO, {"a":live})
	seats.reconcile({}, "", Vector2i.ZERO, {"z":live})
	var restart := Seating.new()
	restart.configure(path)
	restart.reconcile({}, "", Vector2i.ZERO, {"a":live, "z":live})
	check(restart.floor_machine(1) == "z", "a stale home cannot reclaim an address since reused")
	DirAccess.remove_absolute(path)


func test_saved_overflow_beats_a_departed_machines_old_home() -> void:
	var path := "user://overflow-%s.json" % OS.get_process_id()
	var seats := Seating.new()
	seats.configure(path)
	var live := {"state":"connected"}
	seats.reconcile({}, "", Vector2i.ZERO, {"a":live, "z":live})
	var agents := {}
	for i in 4:
		agents["conv:a:%d" % i] = {"machineId":"a", "workspaceId":str(i)}
	seats.reconcile(agents, "", Vector2i.ZERO, {"a":live})
	var restart := Seating.new()
	restart.configure(path)
	restart.reconcile(agents, "", Vector2i.ZERO, {"a":live, "z":live})
	check(restart.occupant(2, 1) == "conv:a:3" and restart.floor_machine(3) == "z", "keep saved overflow before stale home")
	DirAccess.remove_absolute(path)


func test_join_does_not_move_a_reconnected_survivor_to_a_vacated_high_floor() -> void:
	var seats := Seating.new()
	var live := {"state":"connected"}
	var lead := {"conv:z:lead":{"machineId":"z", "workspaceId":"lab"}}
	seats.reconcile(lead, "", Vector2i.ZERO, {"a":live, "b":live, "c":live, "z":live})
	check(seats.occupant(4, 1) == "conv:z:lead", "initial high floor")
	seats.reconcile({})
	seats.reconcile(lead, "", Vector2i.ZERO, {"z":live})
	var survivor := seats.location("conv:z:lead")
	seats.reconcile(lead, "", Vector2i.ZERO, {"a":live, "z":live})
	check(seats.location("conv:z:lead") == survivor, "a recent vacancy is not a pending startup preference")


func test_mixed_preferences_keep_compatible_desks_and_reject_cross_floor_hire() -> void:
	var path := "user://mixed-%s.json" % OS.get_process_id()
	var active := {}
	var agents := {}
	for pc: String in ["b", "a"]:
		var key := "conv:%s:lead" % pc
		agents[key] = {"machineId":pc, "workspaceId":"shared"}
		active[JSON.stringify([[pc, "shared"], key]).sha256_text()] = 6 if pc == "b" else 2
	agents["conv:a:clash"] = {"machineId":"a", "workspaceId":"other"}
	active[JSON.stringify([["a", "other"], "conv:a:clash"]).sha256_text()] = 3
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"active":active}))
	file.close()
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile(agents)
	check(seats.occupant(1, 4) == "conv:a:clash" and seats.occupant(1, 5) == "conv:a:lead", "deterministic same-machine room conflict resolution")
	check(seats.occupant(2, 7) == "conv:b:lead", "machine-local desks do not collide across machines")
	seats.reconcile(agents, "conv:b:lead", Vector2i(1, 12))
	check(seats.occupant(2, 7) == "conv:b:lead", "receipt cannot claim another machine's empty room")
	DirAccess.remove_absolute(path)


func test_stale_preferences_have_a_single_limit_across_restarts() -> void:
	var path := "user://seating-cache-%s.json" % OS.get_process_id()
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile(_roster(300))
	var restart := Seating.new()
	restart.configure(path)
	restart.reconcile(_roster(44))
	restart.reconcile({})
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var recent: Dictionary = saved.recent
	check(recent.size() <= 256 and not recent.is_empty(), "unreported and removed rows share the stale limit")
	for digest: String in recent:
		check(digest.length() == 64 and digest.is_valid_hex_number(), "only SHA-256 keys survive eviction")
	DirAccess.remove_absolute(path)


func test_workspace_returns_to_remembered_room_after_restart_without_conv_ids() -> void:
	var path := "user://seating-ws-restart-%s.json" % OS.get_process_id()
	var live := {"state": "connected"}
	var machines := {"pc1": live, "pc2": live}
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile({
		"selection:pc1:1": {"machineId": "pc1", "workspaceId": "alpha"},
		"term:pc1:2": {"machineId": "pc1", "workspaceId": "beta"},
		"term:pc1:3": {"machineId": "pc1", "workspaceId": "gamma"},
		"selection:pc2:1": {"machineId": "pc2", "workspaceId": "delta"},
		"term:pc2:2": {"machineId": "pc2", "workspaceId": "epsilon"},
	}, "", Vector2i.ZERO, machines)
	check(seats.location("term:pc1:2") == Vector2i(1, 5), "beta starts in room 2")
	check(seats.location("term:pc1:3") == Vector2i(1, 9), "gamma starts in room 3")
	check(seats.location("term:pc2:2") == Vector2i(2, 5), "epsilon starts in floor 2 room 2")
	var solo := Seating.new()
	solo.configure(path)
	solo.reconcile({"term:pc1:solo-beta": {"machineId": "pc1", "workspaceId": "beta"}}, "", Vector2i.ZERO, machines)
	check(solo.location("term:pc1:solo-beta") == Vector2i(1, 5), "solo returning workspace uses remembered room 2 over vacant room 1")
	var restart := Seating.new()
	restart.configure(path)
	var returning := {
		"selection:pc1:000-new": {"machineId": "pc1", "workspaceId": "fresh"},
		"selection:pc1:zzz-alpha": {"machineId": "pc1", "workspaceId": "alpha"},
		"selection:pc1:zzz-gamma": {"machineId": "pc1", "workspaceId": "gamma"},
		"term:pc2:zzz-epsilon": {"machineId": "pc2", "workspaceId": "epsilon"},
	}
	restart.reconcile(returning, "", Vector2i.ZERO, machines)
	check(restart.location("selection:pc1:zzz-alpha") == Vector2i(1, 1), "alpha keeps room 1 without conv id")
	check(restart.location("selection:pc1:zzz-gamma") == Vector2i(1, 9), "gamma returns to room 3 without conv id")
	check(restart.location("selection:pc1:000-new") == Vector2i(1, 5), "new workspace takes remaining vacant room instead of stealing alpha")
	check(restart.location("term:pc2:zzz-epsilon") == Vector2i(2, 5), "second machine workspace returns to remembered room")
	DirAccess.remove_absolute(path)


func test_workspace_returns_to_remembered_room_after_temporary_empty() -> void:
	var seats := Seating.new()
	var agents := {
		"term:pc:1": {"machineId": "pc", "workspaceId": "alpha"},
		"term:pc:2": {"machineId": "pc", "workspaceId": "beta"},
		"term:pc:3": {"machineId": "pc", "workspaceId": "gamma"},
	}
	seats.reconcile(agents)
	check(seats.location("term:pc:2") == Vector2i(1, 5), "beta starts in room 2")
	check(seats.location("term:pc:3") == Vector2i(1, 9), "gamma starts in room 3")
	seats.reconcile({"term:pc:3": agents["term:pc:3"]})
	check(seats.occupant(1, 1) == "" and seats.occupant(1, 5) == "", "rooms 1 and 2 are vacant")
	seats.reconcile({
		"term:pc:3": agents["term:pc:3"],
		"selection:pc:new-beta": {"machineId": "pc", "workspaceId": "beta"},
	})
	check(seats.location("selection:pc:new-beta") == Vector2i(1, 5), "beta returns to room 2 even when room 1 is vacant")
	seats.reconcile({})
	seats.reconcile({"selection:pc:new-gamma": {"machineId": "pc", "workspaceId": "gamma"}})
	check(seats.location("selection:pc:new-gamma") == Vector2i(1, 9), "gamma returns to room 3 after full empty")


func test_remembered_room_is_skipped_when_occupied_by_another_live_workspace() -> void:
	var seats := Seating.new()
	seats.reconcile({
		"term:pc:1": {"machineId": "pc", "workspaceId": "alpha"},
		"term:pc:2": {"machineId": "pc", "workspaceId": "beta"},
	})
	check(seats.location("term:pc:2") == Vector2i(1, 5), "beta starts in room 2")
	seats.reconcile({
		"term:pc:1": {"machineId": "pc", "workspaceId": "alpha"},
		"term:pc:intruder": {"machineId": "pc", "workspaceId": "intruder"},
	})
	check(seats.location("term:pc:intruder") == Vector2i(1, 5), "vacant room remains reusable")
	seats.reconcile({
		"term:pc:1": {"machineId": "pc", "workspaceId": "alpha"},
		"term:pc:intruder": {"machineId": "pc", "workspaceId": "intruder"},
		"term:pc:beta-return": {"machineId": "pc", "workspaceId": "beta"},
	})
	check(seats.occupant(1, 5) == "term:pc:intruder", "never evict a live occupant")
	check(seats.location("term:pc:beta-return") == Vector2i(1, 9), "returning workspace skips occupied remembered room")
	seats.reconcile({})
	seats.reconcile({
		"term:pc:beta-again": {"machineId": "pc", "workspaceId": "beta"},
		"term:pc:intruder-again": {"machineId": "pc", "workspaceId": "intruder"},
	})
	check(seats.location("term:pc:intruder-again") == Vector2i(1, 5), "latest occupant owns the reused room")
	check(seats.location("term:pc:beta-again") == Vector2i(1, 9), "beta remembers its new room")


func test_remembered_room_respects_startup_waiting_reservation() -> void:
	var path := "user://seating-ws-wait-%s.json" % OS.get_process_id()
	var active := {JSON.stringify([["pc", "reserved"], "conv:pc:slow"]).sha256_text(): 4}
	var rooms := {JSON.stringify(["pc", "beta"]).sha256_text(): 4}
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"active": active, "rooms": rooms}))
	file.close()
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile({"term:pc:beta": {"machineId": "pc", "workspaceId": "beta"}})
	check(seats.location("term:pc:beta") != Vector2i(1, 5), "do not claim room reserved by startup waiting slot")
	seats.reconcile({
		"term:pc:beta": {"machineId": "pc", "workspaceId": "beta"},
		"conv:pc:slow": {"machineId": "pc", "workspaceId": "reserved"},
	})
	check(seats.location("conv:pc:slow") == Vector2i(1, 5), "waiting conv lead restores into its reserved room")
	DirAccess.remove_absolute(path)


func test_workspace_room_memory_preserves_multi_room_overflow() -> void:
	var path := "user://seating-ws-overflow-%s.json" % OS.get_process_id()
	var seats := Seating.new()
	seats.configure(path)
	var agents := {"term:pc:alpha": {"machineId": "pc", "workspaceId": "alpha"}}
	for i in 6:
		agents["term:pc:beta-%d" % i] = {"machineId": "pc", "workspaceId": "beta"}
	seats.reconcile(agents)
	for i in 4:
		check(seats.location("term:pc:beta-%d" % i) == Vector2i(1, 5 + i), "beta primary room desk %d" % i)
	check(seats.location("term:pc:beta-4") == Vector2i(1, 9), "beta overflow desk 1")
	check(seats.location("term:pc:beta-5") == Vector2i(1, 10), "beta overflow desk 2")
	var restart := Seating.new()
	restart.configure(path)
	var returning := {}
	for i in 5:
		returning["selection:pc:next-%d" % i] = {"machineId": "pc", "workspaceId": "beta"}
	restart.reconcile(returning)
	for i in 4:
		check(restart.location("selection:pc:next-%d" % i) == Vector2i(1, 5 + i), "primary room restored on overflow restart %d" % i)
	check(restart.location("selection:pc:next-4") == Vector2i(1, 1), "fifth lead overflows normally into vacant room")
	DirAccess.remove_absolute(path)


func test_workspace_room_privacy_malformed_legacy_and_stale_limit() -> void:
	var path := "user://seating-ws-privacy-%s.json" % OS.get_process_id()
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile({
		"term:secret-pc:pane": {
			"machineId": "secret-pc",
			"workspaceId": "secret-ws",
			"label": "SecretLabel",
			"paneId": "secret-pane",
		},
	})
	var saved := FileAccess.get_file_as_string(path)
	check(not saved.is_empty(), "workspace preference persisted without conv id")
	for raw: String in ["secret-pc", "secret-ws", "SecretLabel", "secret-pane"]:
		check(not saved.contains(raw), "no raw fields in seating.json: " + raw)
	var parsed: Variant = JSON.parse_string(saved) if not saved.is_empty() else null
	check(parsed is Dictionary, "saved seating JSON parses as dictionary")
	if parsed is Dictionary:
		var data: Dictionary = parsed
		check(data.has("rooms") and data.rooms is Dictionary, "rooms map saved")
		if data.get("rooms") is Dictionary:
			var rooms: Dictionary = data.rooms
			check(rooms.size() == 1, "one workspace room saved")
			for digest: String in rooms:
				check(digest.length() == 64 and ("0x" + digest).is_valid_hex_number(true), "hashed workspace key")
				var room_slot: float = rooms[digest]
				check(int(room_slot) == 0, "room start slot stored")

	# Legacy seating.json without rooms field loads cleanly.
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"active": {}, "recent": {}, "homes": {}}))
	file.close()
	var legacy := Seating.new()
	legacy.configure(path)
	legacy.reconcile({"term:pc:1": {"machineId": "pc", "workspaceId": "legacy"}})
	check(legacy.location("term:pc:1") == Vector2i(1, 1), "legacy seating.json loads cleanly")

	# Malformed rooms entries are ignored while valid SHA-256 room-aligned entries load.
	var good_digest := JSON.stringify(["pc", "good"]).sha256_text()
	var unaligned_digest := JSON.stringify(["pc", "unaligned"]).sha256_text()
	var negative_digest := JSON.stringify(["pc", "negative"]).sha256_text()
	var huge_digest := JSON.stringify(["pc", "huge"]).sha256_text()
	var frac_digest := JSON.stringify(["pc", "frac"]).sha256_text()
	var bad_type_digest := JSON.stringify(["pc", "badtype"]).sha256_text()
	file = FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({
		"rooms": {
			"raw-machine:workspace": 4,
			"z".repeat(64): 4,
			good_digest: 8,
			unaligned_digest: 5,
			negative_digest: -4,
			huge_digest: 1_000_004,
			frac_digest: 4.5,
			bad_type_digest: "4",
		},
	}))
	file.close()
	var malformed := Seating.new()
	malformed.configure(path)
	malformed.reconcile({
		"term:pc:good": {"machineId": "pc", "workspaceId": "good"},
		"term:pc:unaligned": {"machineId": "pc", "workspaceId": "unaligned"},
	})
	check(malformed.location("term:pc:good") == Vector2i(1, 9), "valid workspace room entry loaded")
	check(malformed.location("term:pc:unaligned") == Vector2i(1, 1), "non-room-aligned entry ignored")

	# Non-dictionary rooms field is ignored cleanly.
	file = FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"rooms": "bad"}))
	file.close()
	var wrong_shape := Seating.new()
	wrong_shape.configure(path)
	wrong_shape.reconcile({"term:pc:1": {"machineId": "pc", "workspaceId": "ws"}})
	check(wrong_shape.location("term:pc:1") == Vector2i(1, 1), "non-dictionary rooms ignored")

	# Stale workspace room entries respect RECENT_LIMIT.
	var limit_seats := Seating.new()
	limit_seats.configure(path)
	var many := {}
	for i in 300:
		many["term:pc:%03d" % i] = {"machineId": "pc", "workspaceId": "ws-%03d" % i}
	limit_seats.reconcile(many)
	limit_seats.reconcile({})
	var limit_text := FileAccess.get_file_as_string(path)
	var limit_parsed: Variant = JSON.parse_string(limit_text) if not limit_text.is_empty() else null
	check(limit_parsed is Dictionary, "limit seating JSON parses as dictionary")
	if limit_parsed is Dictionary:
		var limit_data: Dictionary = limit_parsed
		check(limit_data.get("rooms") is Dictionary, "stale rooms map saved")
		if limit_data.get("rooms") is Dictionary:
			var stale_rooms: Dictionary = limit_data.rooms
			check(stale_rooms.size() <= 256 and not stale_rooms.is_empty(), "stale workspace rooms respect RECENT_LIMIT")
			for digest: String in stale_rooms:
				check(digest.length() == 64 and ("0x" + digest).is_valid_hex_number(true), "only SHA-256 keys survive")
				var slot: float = stale_rooms[digest]
				check(slot >= 0 and slot <= 1_000_000 and slot == floorf(slot) and int(slot) % 4 == 0, "valid room starts only")
	DirAccess.remove_absolute(path)


func test_empty_startup_reconcile_preserves_saved_active_seats() -> void:
	var path := "user://seating-empty-startup-%s.json" % OS.get_process_id()
	var live := {"state": "connected"}
	var machines := {"pc1": live, "pc2": live}
	var seats := Seating.new()
	seats.configure(path)
	var a1 := {"machineId": "pc1", "workspaceId": "ws1", "paneId": "p1", "keyKind": "conv"}
	var b1 := {"machineId": "pc2", "workspaceId": "ws2", "paneId": "p2", "keyKind": "conv"}
	seats.reconcile({"conv:pc1:one": a1, "selection:pc2:old": b1}, "", Vector2i.ZERO, machines)
	var before := FileAccess.get_file_as_string(path)
	check(not before.is_empty(), "initial seats persisted")

	# Empty startup reconciles before any machine connects must not overwrite or demote active seats.
	var empty := Seating.new()
	empty.configure(path)
	empty.reconcile({})
	empty.reconcile({}, "", Vector2i.ZERO, {})
	empty.reconcile({}, "", Vector2i.ZERO, {"pc1": {"state": "offline"}})
	check(FileAccess.get_file_as_string(path) == before, "empty startup leaves seating.json intact")

	# Restart after empty startup still restores exact seats without empty gap floors.
	var restart := Seating.new()
	restart.configure(path)
	restart.reconcile({"conv:pc3:new": {"machineId": "pc3", "workspaceId": "ws3"}}, "", Vector2i.ZERO, {"pc3": live})
	check(restart.floor_count == 1 and restart.location("conv:pc3:new") == Vector2i(1, 1), "new machine starts on floor 1 without empty gap floors")
	restart.reconcile({
		"conv:pc3:new": {"machineId": "pc3", "workspaceId": "ws3"},
		"conv:pc1:one": a1,
		"selection:pc2:new-hash": b1,
	}, "", Vector2i.ZERO, {"pc1": live, "pc2": live, "pc3": live})
	check(restart.location("conv:pc1:one") == Vector2i(1, 1), "conv lead restored after empty startup")
	check(restart.location("selection:pc2:new-hash") == Vector2i(2, 1), "selection pane restored after empty startup")
	check(restart.location("conv:pc3:new") == Vector2i(3, 1), "new machine sits after restored machines")

	# Headless partial-then-empty reconcile without machines dict keeps unreported waiting entries in active.
	var headless := Seating.new()
	headless.configure(path)
	headless.reconcile({"conv:pc1:one": a1})
	headless.reconcile({})
	var after_headless: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var headless_active: Dictionary = after_headless.get("active", {})
	var pc2_id := JSON.stringify(["pane", ["pc2", "ws2"], "p2"]).sha256_text()
	check(headless_active.has(pc2_id), "unreported seat stays in active after headless empty reconcile")
	DirAccess.remove_absolute(path)


func test_partial_multi_machine_startup_keeps_unconnected_active_and_demotes_vanished() -> void:
	var path := "user://seating-partial-mm-%s.json" % OS.get_process_id()
	var live := {"state": "connected"}
	var machines := {"pc-a": live, "pc-b": live}
	var a1 := {"machineId": "pc-a", "workspaceId": "ws-a", "paneId": "pa1", "keyKind": "conv"}
	var a2 := {"machineId": "pc-a", "workspaceId": "ws-a", "paneId": "pa2", "keyKind": "conv"}
	var b1 := {"machineId": "pc-b", "workspaceId": "ws-b", "paneId": "pb1", "keyKind": "conv"}
	var b2 := {"machineId": "pc-b", "workspaceId": "ws-b", "paneId": "pb2", "keyKind": "conv"}

	# Part A: Machine A (floor 1) connects first with a2 vanished; Machine B (floor 2) has not connected yet.
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile({
		"conv:pc-a:1": a1,
		"conv:pc-a:2": a2,
		"selection:pc-b:run1-1": b1,
		"selection:pc-b:run1-2": b2,
	}, "", Vector2i.ZERO, machines)
	check(seats.location("conv:pc-a:1") == Vector2i(1, 1) and seats.location("conv:pc-a:2") == Vector2i(1, 2), "machine A seats on floor 1")
	check(seats.location("selection:pc-b:run1-1") == Vector2i(2, 1) and seats.location("selection:pc-b:run1-2") == Vector2i(2, 2), "machine B seats on floor 2")

	var partial := Seating.new()
	partial.configure(path)
	partial.reconcile({"conv:pc-a:1": a1}, "", Vector2i.ZERO, {"pc-a": live})
	var saved_a: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var active_a: Dictionary = saved_a.get("active", {})
	var recent_a: Dictionary = saved_a.get("recent", {})
	var a2_id := JSON.stringify([["pc-a", "ws-a"], "conv:pc-a:2"]).sha256_text()
	var b1_id := JSON.stringify(["pane", ["pc-b", "ws-b"], "pb1"]).sha256_text()
	var b2_id := JSON.stringify(["pane", ["pc-b", "ws-b"], "pb2"]).sha256_text()
	check(active_a.has(b1_id) and active_a.has(b2_id), "unconnected machine B stays in active")
	check(not active_a.has(a2_id) and recent_a.has(a2_id), "vanished agent on connected machine A moves to recent")

	# Second restart: vanished a2 does not hold desk (1, 2), while machine B's seat restores without a gap floor.
	var restart := Seating.new()
	restart.configure(path)
	var a_new := {"machineId": "pc-a", "workspaceId": "ws-a", "paneId": "pa-new", "keyKind": "conv"}
	var c1 := {"machineId": "pc-c", "workspaceId": "ws-c", "paneId": "pc1", "keyKind": "conv"}
	restart.reconcile({"conv:pc-a:1": a1, "conv:pc-a:new": a_new, "conv:pc-c:1": c1}, "", Vector2i.ZERO, {"pc-a": live, "pc-c": live})
	check(restart.location("conv:pc-a:new") == Vector2i(1, 2), "vanished agent from connected machine A no longer reserves desk 2")
	check(restart.floor_count == 2 and restart.location("conv:pc-c:1") == Vector2i(2, 1), "new machine C leaves no empty gap floor for unconnected machine B")
	restart.reconcile({
		"conv:pc-a:1": a1,
		"conv:pc-a:new": a_new,
		"conv:pc-c:1": c1,
		"selection:pc-b:run2-2": b2,
		"selection:pc-b:run2-1": b1,
	}, "", Vector2i.ZERO, {"pc-a": live, "pc-b": live, "pc-c": live})
	check(restart.location("selection:pc-b:run2-1") == Vector2i(2, 1), "machine B pane 1 restores to desk 1 on floor 2")
	check(restart.location("selection:pc-b:run2-2") == Vector2i(2, 2), "machine B pane 2 restores to desk 2 on floor 2")
	check(restart.location("conv:pc-c:1") == Vector2i(3, 1), "machine C moves cleanly behind restored machine B")

	# Part B: Reverse order — Machine B connects first while Machine A has not connected yet.
	var seats_b := Seating.new()
	seats_b.configure(path)
	seats_b.reconcile({
		"conv:pc-a:1": a1,
		"selection:pc-b:run1-1": b1,
		"selection:pc-b:run1-2": b2,
	}, "", Vector2i.ZERO, machines)
	var partial_b := Seating.new()
	partial_b.configure(path)
	partial_b.reconcile({"selection:pc-b:run2-1": b1}, "", Vector2i.ZERO, {"pc-b": live})
	var saved_b: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var active_b: Dictionary = saved_b.get("active", {})
	var recent_b: Dictionary = saved_b.get("recent", {})
	var a1_id := JSON.stringify([["pc-a", "ws-a"], "conv:pc-a:1"]).sha256_text()
	check(active_b.has(a1_id), "unconnected machine A stays in active")
	check(not active_b.has(b2_id) and recent_b.has(b2_id), "vanished agent on connected machine B moves to recent")
	var restart_b := Seating.new()
	restart_b.configure(path)
	restart_b.reconcile({"conv:pc-c:1": c1}, "", Vector2i.ZERO, {"pc-c": live})
	check(restart_b.floor_count == 1 and restart_b.location("conv:pc-c:1") == Vector2i(1, 1), "new machine C has no empty gap floors")
	restart_b.reconcile({"conv:pc-c:1": c1, "conv:pc-a:1": a1}, "", Vector2i.ZERO, {"pc-a": live, "pc-c": live})
	check(restart_b.location("conv:pc-a:1") == Vector2i(1, 1), "machine A restores to floor 1 desk 1")
	check(restart_b.location("conv:pc-c:1") == Vector2i(2, 1), "machine C shifts behind restored machine A")
	DirAccess.remove_absolute(path)


func test_legacy_sparse_seating_drops_empty_vps_gap_and_groups_machine_floors() -> void:
	var path := "user://seating-legacy-gap-%s.json" % OS.get_process_id()
	var live := {"state": "connected"}
	var machines := {"vps": live, "omarchy": live, "mac": live, "book": live}
	var ghost_id := JSON.stringify([["vps", "closed-ws"], "conv:vps:ghost"]).sha256_text()
	var legacy := {
		"homes": {
			"omarchy".sha256_text(): 2,
			"vps".sha256_text(): 4,
			"mac".sha256_text(): 5,
			"book".sha256_text(): 6,
		},
		"active": {
			JSON.stringify([["vps", "ovis"], "conv:vps:ovis"]).sha256_text(): 0,
			JSON.stringify([["omarchy", "ovis-world"], "conv:omarchy:ow"]).sha256_text(): 12,
			JSON.stringify([["omarchy", "orchestrator"], "conv:omarchy:orch"]).sha256_text(): 16,
			ghost_id: 24,
			JSON.stringify([["vps", "agents-app"], "conv:vps:agents"]).sha256_text(): 36,
			JSON.stringify([["vps", "banx-app"], "conv:vps:banx"]).sha256_text(): 40,
			JSON.stringify([["vps", "hidden"], "conv:vps:hidden"]).sha256_text(): 44,
		},
		"rooms": {
			JSON.stringify(["vps", "ovis"]).sha256_text(): 0,
			JSON.stringify(["omarchy", "ovis-world"]).sha256_text(): 12,
			JSON.stringify(["omarchy", "orchestrator"]).sha256_text(): 16,
			JSON.stringify(["vps", "agents-app"]).sha256_text(): 36,
			JSON.stringify(["vps", "banx-app"]).sha256_text(): 40,
			JSON.stringify(["vps", "hidden"]).sha256_text(): 44,
		},
		"recent": {},
	}
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(legacy))
	file.close()
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile({
		"conv:vps:ovis": {"machineId": "vps", "workspaceId": "ovis", "keyKind": "conv"},
		"conv:vps:agents": {"machineId": "vps", "workspaceId": "agents-app", "keyKind": "conv"},
		"conv:vps:banx": {"machineId": "vps", "workspaceId": "banx-app", "keyKind": "conv"},
		"conv:vps:hidden": {"machineId": "vps", "workspaceId": "hidden", "keyKind": "conv"},
		"conv:omarchy:ow": {"machineId": "omarchy", "workspaceId": "ovis-world", "keyKind": "conv"},
		"conv:omarchy:orch": {"machineId": "omarchy", "workspaceId": "orchestrator", "keyKind": "conv"},
	}, "", Vector2i.ZERO, machines)
	check(seats.floor_count == 5, "four machines with one overflow need five floors, not six")
	var vps_floors: Array[int] = []
	for f in range(1, seats.floor_count + 1):
		if seats.floor_machine(f) == "vps":
			vps_floors.append(f)
	check(vps_floors.size() == 2 and vps_floors[1] == vps_floors[0] + 1, "vps gets two adjacent floors with no empty gap")
	for f in vps_floors:
		var any_lead := false
		for d in range(1, 13):
			if not seats.occupant(f, d).is_empty():
				any_lead = true
		check(any_lead, "no empty vps floor remains")
	var first := vps_floors[0]
	check(seats.location("conv:vps:ovis") == Vector2i(first, 1), "ovis keeps its desk")
	check(seats.location("conv:vps:agents") == Vector2i(first, 5)
		and seats.location("conv:vps:banx") == Vector2i(first, 9), "overflow rooms fill the first vps floor's vacant rooms")
	check(seats.location("conv:vps:hidden") == Vector2i(first + 1, 9), "the room that does not fit keeps its place upstairs")
	DirAccess.remove_absolute(path)


func _lead(machine: String, workspace: String) -> Dictionary:
	return {"machineId": machine, "workspaceId": workspace, "keyKind": "conv"}


# Saved machine-local slots by "workspace/name", as a previous version left them.
func _sparse(path: String, machine: String, slots: Dictionary) -> Dictionary:
	var agents := {}
	var active := {}
	var owners := {}
	for id: String in slots:
		var workspace := id.get_slice("/", 0)
		var key := "conv:%s:%s" % [machine, id]
		agents[key] = _lead(machine, workspace)
		var digest := JSON.stringify([[machine, workspace], key]).sha256_text()
		active[digest] = slots[id]
		owners[digest] = machine.sha256_text()
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"active": active, "owners": owners, "homes": {machine.sha256_text(): 1}}))
	file.close()
	return agents


func _saved(path: String, section: String) -> Dictionary[String, int]:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var entries: Dictionary = data[section]
	var slots: Dictionary[String, int] = {}
	for id: String in entries:
		var slot: float = entries[id]
		slots[id] = int(slot)
	return slots


func test_saved_overflow_uses_lounge_after_its_roster_completes() -> void:
	var path := "user://seating-saved-lounge-%s.json" % OS.get_process_id()
	var agents := _sparse(path, "pc", {"a/0": 0, "a/1": 1, "a/2": 2, "a/3": 3, "b/0": 4, "c/0": 8,
		"a/4": 12, "a/5": 13})
	var seats := Seating.new()
	seats.configure(path)
	var partial := agents.duplicate()
	partial.erase("conv:pc:a/1")
	seats.reconcile(partial)
	check(seats.location("conv:pc:a/4") == Vector2i(2, 1), "hold the saved desk while the roster is incomplete")
	seats.reconcile(agents)
	check(seats.floor_count == 1 and seats.location("conv:pc:a/4") == Vector2i(1, 13)
		and seats.location("conv:pc:a/5") == Vector2i(1, 14), "old overflow floor becomes lounge seats")
	check(seats.location("conv:pc:a/1") == Vector2i(1, 2), "preserve the reserved desk")
	var digest := JSON.stringify([["pc", "a"], "conv:pc:a/4"]).sha256_text()
	check(not _saved(path, "active").has(digest), "lounge placement is session-only")
	var restart := Seating.new()
	restart.configure(path)
	agents.erase("conv:pc:a/1")
	restart.reconcile(agents, "", Vector2i.ZERO, {"pc": {"state":"connected"}})
	check(restart.location("conv:pc:a/4") == Vector2i(1, 2), "restarting with room seats the lead at a desk")
	DirAccess.remove_absolute(path)


func test_complete_startup_uses_vacated_reservations_before_lounge_overflow() -> void:
	var path := "user://seating-released-lounge-%s.json" % OS.get_process_id()
	var slots := {}
	for i in 12:
		slots["old/%02d" % i] = i
	var agents := _sparse(path, "pc", slots)
	agents.erase("conv:pc:old/00")
	for i in 7:
		agents["new%d" % i] = _lead("pc", "old")
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile(agents, "", Vector2i.ZERO, {"pc": {"state":"connected"}})
	check(seats.floor_count == 1 and seats.location("new0") == Vector2i(1, 1)
		and seats.location("new6") == Vector2i(1, 18), "fill the released desk, then couches, in a complete startup snapshot")
	DirAccess.remove_absolute(path)


func test_overflow_lead_takes_a_desk_freed_in_its_workspace_room_downstairs() -> void:
	var seats := Seating.new()
	var agents := {}
	for i in 4:
		agents["a%d" % i] = _lead("pc", "a")
	agents["b"] = _lead("pc", "b")
	agents["c"] = _lead("pc", "c")
	seats.reconcile(agents)
	for i in range(4, 11):
		agents["couch%d" % i] = _lead("pc", "a")
	seats.reconcile(agents)
	agents["a9"] = _lead("pc", "a")
	seats.reconcile(agents)
	check(seats.location("a9") == Vector2i(2, 1), "a colleague overflows once the lounge is full")
	agents.erase("b")
	agents.erase("a2")
	seats.reconcile(agents)
	check(seats.location("a9") == Vector2i(1, 3), "join the team rather than the vacant room")
	check(seats.floor_count == 1, "drop the emptied floor")
	check(seats.location("a0") == Vector2i(1, 1) and seats.location("a3") == Vector2i(1, 4)
		and seats.location("c") == Vector2i(1, 9), "nobody downstairs moves")


func test_the_smallest_overflow_room_gives_up_its_lead_first() -> void:
	var path := "user://seating-smallest-%s.json" % OS.get_process_id()
	var agents := _sparse(path, "pc", {"a/0": 0, "a/1": 1, "a/2": 2, "b/0": 4, "c/0": 8,
		"a/3": 12, "a/4": 13, "a/5": 14, "a/6": 15, "a/7": 16, "d/0": 20})
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile(agents)
	check(seats.location("conv:pc:a/7") == Vector2i(1, 4), "the lone colleague comes down")
	check(seats.location("conv:pc:a/3") == Vector2i(2, 1), "the full room stays together")
	DirAccess.remove_absolute(path)


func test_overflow_room_moves_down_whole_beside_its_own_workspace() -> void:
	var seats := Seating.new()
	var path := "user://seating-pack-room-%s.json" % OS.get_process_id()
	var agents := _sparse(path, "pc", {"a/0": 0, "a/1": 1, "a/2": 2, "a/3": 3, "b/0": 4, "c/0": 8,
		"d/0": 12, "a/4": 17, "a/5": 19})
	seats.configure(path)
	seats.reconcile(agents)
	check(seats.floor_count == 2 and seats.location("conv:pc:a/4") == Vector2i(2, 6), "nothing fits yet")
	agents.erase("conv:pc:b/0")
	seats.reconcile(agents)
	check(seats.location("conv:pc:a/4") == Vector2i(1, 6) and seats.location("conv:pc:a/5") == Vector2i(1, 8),
		"the room whose workspace is already there wins and keeps its desk offsets")
	check(seats.location("conv:pc:d/0") == Vector2i(2, 1), "the other room waits upstairs")
	agents.erase("conv:pc:c/0")
	seats.reconcile(agents)
	check(seats.location("conv:pc:d/0") == Vector2i(1, 9) and seats.floor_count == 1, "the last overflow room drops the floor")
	DirAccess.remove_absolute(path)


func test_saved_three_floor_machine_packs_to_two_and_stays_packed_after_restart() -> void:
	var path := "user://seating-vps-%s.json" % OS.get_process_id()
	var machines := {"vps": {"state": "connected"}}
	var agents := _sparse(path, "vps", {
		"agents-app/0": 0, "agents-app/1": 1, "agents-app/2": 2,
		"banx-app/0": 4, "banx-app/1": 5, "banx-app/2": 6, "banx-app/3": 7,
		"solo/0": 12, "other/0": 16,
		"banx-app/4": 24,
	})
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile(agents, "", Vector2i.ZERO, machines)
	check(seats.floor_count == 2, "five rooms need two floors")
	check(seats.location("conv:vps:banx-app/4") == Vector2i(1, 9), "both banx rooms share floor 1")
	check(seats.location("conv:vps:solo/0") == Vector2i(2, 1) and seats.location("conv:vps:other/0") == Vector2i(2, 5), "floor 2 stays put")
	var digest := JSON.stringify([["vps", "banx-app"], "conv:vps:banx-app/4"]).sha256_text()
	check(_saved(path, "active")[digest] == 8, "save the packed desk")
	var restart := Seating.new()
	restart.configure(path)
	restart.reconcile(agents, "", Vector2i.ZERO, machines)
	for key: String in agents:
		check(restart.location(key) == seats.location(key), "stay packed after a restart: " + key)
	DirAccess.remove_absolute(path)


func test_packed_workspace_remembers_its_new_room() -> void:
	var path := "user://seating-pack-memory-%s.json" % OS.get_process_id()
	var agents := _sparse(path, "pc", {"a/0": 0, "b/0": 4, "c/0": 20})
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile(agents)
	check(seats.location("conv:pc:c/0") == Vector2i(1, 9), "pack the lone upstairs room")
	check(_saved(path, "rooms")[JSON.stringify(["pc", "c"]).sha256_text()] == 8, "remember the packed room")
	DirAccess.remove_absolute(path)


func test_saved_seat_beyond_the_building_cannot_reshuffle_a_floor_later() -> void:
	var path := "user://seating-far-%s.json" % OS.get_process_id()
	var agents := _sparse(path, "pc", {"a/0": 100})
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile(agents)
	var seat := seats.location("conv:pc:a/0")
	check(seats.floor_count == 1 and _saved(path, "active").values() == [seat.y - 1], "save the desk it really has")
	for i in 30:
		agents["conv:pc:new%d" % i] = _lead("pc", "new%d" % i)
	seats.reconcile(agents)
	check(seats.location("conv:pc:a/0") == seat, "a growing building does not revive the old address")
	DirAccess.remove_absolute(path)


func test_packing_respects_seats_that_have_not_reported_yet() -> void:
	var path := "user://seating-pack-wait-%s.json" % OS.get_process_id()
	# Upstairs, a/4 and d fit only where a, b and c have yet to report.
	var agents := _sparse(path, "pc", {"a/0": 0, "a/1": 1, "a/2": 2, "a/3": 3, "b/0": 4, "c/0": 8, "a/4": 12, "d/0": 16})
	var seats := Seating.new()
	seats.configure(path)
	var partial := agents.duplicate()
	for key: String in ["conv:pc:a/1", "conv:pc:a/2", "conv:pc:a/3", "conv:pc:b/0"]:
		partial.erase(key)
	seats.reconcile(partial)
	check(seats.location("conv:pc:a/4") == Vector2i(2, 1) and seats.location("conv:pc:d/0") == Vector2i(2, 5),
		"unreported desks and rooms stay reserved")
	seats.reconcile(agents)
	for i in 5:
		check(seats.location("conv:pc:a/%d" % i) == (Vector2i(1, i + 1) if i < 4 else Vector2i(2, 1)), "everyone gets their own desk")
	check(seats.location("conv:pc:b/0") == Vector2i(1, 5), "the reserved room is still there")
	DirAccess.remove_absolute(path)


func test_packing_below_an_unreported_floor_keeps_the_packed_preference() -> void:
	var path := "user://seating-pack-pending-%s.json" % OS.get_process_id()
	# Nobody on floor 1 has reported. d packs from floor 3 to floor 2, which shows as floor 1 for now.
	var agents := _sparse(path, "pc", {"a/0": 0, "b/0": 4, "c/0": 8, "e/0": 12, "d/0": 24})
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile({"conv:pc:e/0": agents["conv:pc:e/0"], "conv:pc:d/0": agents["conv:pc:d/0"]})
	check(seats.floor_count == 1 and seats.location("conv:pc:d/0") == Vector2i(1, 5), "packed beside e")
	seats.reconcile(agents)
	check(seats.location("conv:pc:a/0") == Vector2i(1, 1) and seats.location("conv:pc:b/0") == Vector2i(1, 5), "floor 1 gets its rooms back")
	check(seats.location("conv:pc:d/0") == Vector2i(2, 5) and seats.floor_count == 2, "d stays on the packed floor")
	DirAccess.remove_absolute(path)


func test_pinned_lead_keeps_its_exact_address_until_released() -> void:
	var path := "user://seating-pinned-%s.json" % OS.get_process_id()
	# a/1 could join its team, and d could take a vacant room on floor 2.
	var agents := _sparse(path, "pc", {"a/0": 0, "b/0": 4, "c/0": 8, "x/0": 12, "a/1": 24, "d/0": 28})
	agents["helper"] = {"machineId": "pc", "parentKey": "conv:pc:a/1"}
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile(agents, "", Vector2i.ZERO, {}, "helper")
	check(seats.location("conv:pc:a/1") == Vector2i(3, 1), "watching a helper pins its lead")
	check(seats.location("conv:pc:d/0") == Vector2i(2, 5), "its neighbour still packs")
	check(seats.packing_held, "remember the deferred move")
	seats.reconcile(agents, "", Vector2i.ZERO, {}, "helper")
	check(seats.location("conv:pc:a/1") == Vector2i(3, 1), "an ordinary refresh does not release it")
	seats.reconcile(agents)
	check(seats.location("conv:pc:a/1") == Vector2i(1, 2) and seats.floor_count == 2, "release packs it down")
	check(not seats.packing_held, "nothing left to do")
	DirAccess.remove_absolute(path)


func test_packing_never_drops_a_floor_below_the_pinned_lead() -> void:
	var live := {"state": "connected"}
	var agents := {"z": _lead("z", "z"), "y": _lead("y", "y")}
	for i in 4:
		agents["a%d" % i] = _lead("a", str(i))
	var machines := {"a": live, "y": live, "z": live}
	var seats := Seating.new()
	seats.reconcile(agents, "", Vector2i.ZERO, machines)
	check(seats.location("a3") == Vector2i(2, 1) and seats.location("y") == Vector2i(3, 1), "a overflows below y")
	agents.erase("a0")
	seats.reconcile(agents, "", Vector2i.ZERO, machines, "y")
	check(seats.location("y") == Vector2i(3, 1) and seats.packing_held, "packing another machine would renumber the pinned floor")
	seats.reconcile(agents, "", Vector2i.ZERO, machines)
	check(seats.location("a3") == Vector2i(1, 1) and seats.location("y") == Vector2i(2, 1)
		and seats.location("z") == Vector2i(3, 1), "pack and renumber once released")


func test_desk_closed_while_the_game_was_off_is_packed_on_the_first_roster() -> void:
	var path := "user://seating-closed-offline-%s.json" % OS.get_process_id()
	var live := {"state": "connected"}
	var agents := _sparse(path, "pc", {"a/0": 0, "a/1": 1, "a/2": 2, "a/3": 3, "b/0": 4, "c/0": 8, "a/4": 12})
	var partial := agents.duplicate()
	partial.erase("conv:pc:a/1")
	var seats := Seating.new()
	seats.configure(path)
	seats.reconcile(partial)
	check(seats.location("conv:pc:a/4") == Vector2i(2, 1), "keep the desk until the machine has reported")
	seats.reconcile(partial, "", Vector2i.ZERO, {"other": live})
	check(seats.location("conv:pc:a/4") == Vector2i(2, 1), "another machine reporting releases nothing")
	seats.reconcile(partial, "", Vector2i.ZERO, {"pc": live, "other": live})
	check(seats.location("conv:pc:a/4") == Vector2i(1, 2), "a complete roster releases the desk and fills it at once")
	check(seats.location("conv:pc:a/0") == Vector2i(1, 1) and seats.location("conv:pc:a/3") == Vector2i(1, 4), "nobody else moves")
	var digest := JSON.stringify([["pc", "a"], "conv:pc:a/4"]).sha256_text()
	check(_saved(path, "active")[digest] == 1, "save the packed desk")
	DirAccess.remove_absolute(path)


func test_bookmarked_floor_moves_back_up_when_an_earlier_floor_reports() -> void:
	var path := "user://seating-bookmark-%s.json" % OS.get_process_id()
	var agents := _sparse(path, "pc", {"a/0": 0, "b/0": 4, "c/0": 8, "d/0": 12, "e/0": 16, "f/0": 20, "g/0": 24})
	var seats := Seating.new()
	seats.configure(path)
	var partial := agents.duplicate()
	for id: String in ["a", "b", "c"]:
		partial.erase("conv:pc:%s/0" % id)
	seats.reconcile(partial)
	check(seats.location("conv:pc:d/0") == Vector2i(1, 1) and seats.location("conv:pc:g/0") == Vector2i(2, 1), "compact startup floors")
	var first := seats.bookmark(1)
	var second := seats.bookmark(2)
	seats.reconcile(agents)
	check(seats.find_floor(first) == 2 and seats.find_floor(second) == 3, "follow the same floors to their saved numbers")
	seats.reconcile({"conv:pc:a/0": agents["conv:pc:a/0"]})
	check(seats.find_floor(second) == 0 and seats.find_floor(second, true) == 1, "a dropped floor falls back only on request")
	DirAccess.remove_absolute(path)


func test_break_frees_a_desk_and_swap_keeps_both_leads_live() -> void:
	var seats := Seating.new()
	var agents := {}
	for i in 12:
		agents[str(i)] = {"machineId":"pc", "workspaceId":"w"}
	agents["helper"] = {"machineId":"pc", "parentKey":"0"}
	seats.reconcile(agents)
	var home := seats.location("0")
	check(seats.has_method("move_lead"), "support moving between desk and lounge")
	if not seats.has_method("move_lead"):
		return
	check(is_same(seats.call("move_lead", "0", 13), true), "send to a free couch")
	check(seats.occupant(1, home.y) == "" and seats.location("helper") == Vector2i(1, 13), "team moves")
	check(is_same(seats.call("move_lead", "1", 13), false), "never double book")
	agents["new"] = {"machineId":"pc", "workspaceId":"w"}
	seats.reconcile(agents, "new", home)
	check(seats.floor_count == 1 and seats.occupant(1, home.y) == "new", "reuse the desk")
	check(is_same(seats.call("move_lead", "0", home.y), true), "swap with the new hire")
	agents.erase("1")
	seats.reconcile(agents)
	check(seats.location("0") == home and seats.occupant(1, 13) == "new", "survive roster churn")
	check(is_same(seats.call("move_lead", "new", 2), true), "return to available desk")
	check(seats.occupant(1, 13) == "" and seats.occupant(1, 2) == "new", "release the couch")
