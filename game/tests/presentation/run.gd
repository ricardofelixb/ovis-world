extends SceneTree

const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")
const Updates = preload("res://core/interaction/lead_updates.gd")
const Notice = preload("res://core/interaction/lead_notice.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	var loader := Loader.new()
	root.add_child(loader)
	loader.switch_to(&"meridian")
	var desk := loader.binder
	var bootstrap := OS.read_string_from_stdin().strip_edges().split(" ")
	var updates := Updates.new()
	var notice := Notice.new()
	if bootstrap[2] == "hc-preview":
		root.add_child(updates)
		updates.setup(session)
		root.add_child(notice)
		notice.setup(session, updates, desk)
	else:
		updates.free()
		notice.free()
	session.link.connect_local(bootstrap[0].to_int(), bootstrap[1])
	process_frame.connect(session.link.poll)
	while session.mirror.agents.is_empty():
		await process_frame
	var cues := desk.stations[0].cues
	match bootstrap[2]:
		"hc-preview":
			await _hc_preview(session, desk, notice)
		"reconnect":
			assert(cues.steam)
			print("advance")
			while desk.board.header != "RECONNECTING":
				await process_frame
			assert(not cues.steam)
			while cues.pose != &"done-unseen":
				await process_frame
		"helpers":
			assert(desk.rack.units == 1)
			print("advance")
			while desk.rack.units != 0:
				await process_frame
	process_frame.disconnect(session.link.poll)
	session.link.stop()
	quit()


func _hc_preview(session: SessionState, desk: Loader.DeskBinder, notice: Notice) -> void:
	const KEY := "conv:local:t3"
	const OTHER := "conv:remote:t3"
	assert(_row(session, KEY).has("previewStamp"), "hc seats need a preview stamp")
	while not desk._previews.has(KEY) or desk._previews[KEY].work.get("steps", []) != ["Checking the clock"]:
		await process_frame
	var cues := desk.stations[desk.seating.location(KEY).y - 1].cues
	assert(cues.steam and desk._previews[KEY].reply.is_empty())
	assert(not _row(session, OTHER).get("finishSeen", false))
	print("hc:finish-status")
	while session.mirror.agents[KEY].attention == "working":
		await process_frame
	assert(not notice._card.visible and cues.pose == &"idle", "status before turn isn't a new finish")
	print("hc:finish-turn")
	while not notice._card.visible:
		await process_frame
	assert(notice._reply.text == "The clock is set." and cues.pose == &"done-unseen")
	assert(desk.finish_reply(KEY, desk.finish_token(KEY)) == notice._reply.text)
	desk.share_seen(KEY)
	while not _row(session, KEY).get("finishSeen", false):
		await process_frame
	assert(cues.pose == &"idle" and not notice._card.visible)
	assert(not _row(session, OTHER).get("finishSeen", false), "marks are scoped to the machine")
	print("hc:replace-labels")
	while _row(session, KEY).get("modelLabel") != "Label changed":
		await process_frame
	assert(session.mirror.agents[KEY].finishSeen and not notice._card.visible)
	print("hc:next-finish")
	while not notice._card.visible:
		await process_frame
	assert(cues.pose == &"done-unseen" and notice._reply.text == "The fallback is clean.")
	assert(desk.finish_reply(KEY, desk.finish_token(KEY)) == notice._reply.text)
	print("hc:seen-by-herdr")
	while _finish_id(_row(session, KEY)) != 4:
		await process_frame
	assert(_row(session, KEY).get("attention") == "idle" and cues.pose == &"idle" and not notice._card.visible)
	print("hc:verified")


func _row(session: SessionState, key: String) -> Dictionary:
	return session.mirror.agents[key]


func _finish_id(row: Dictionary) -> Variant:
	var finish: Dictionary = row.get("finish", {})
	return finish.get("id")
