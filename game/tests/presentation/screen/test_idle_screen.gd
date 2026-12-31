extends "res://tests/case.gd"

const IdleScreen = preload("res://worlds/shared/idle_screen.gd")
const TerminalView = preload("res://core/terminal/terminal_view.gd")


func _make_viewport() -> SubViewport:
	var view := SubViewport.new()
	view.size = Vector2i(1920, 1080)
	view.size_2d_override = Vector2i(1920, 1080)
	view.size_2d_override_stretch = true
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	return view


func _working() -> Dictionary:
	return {"key":"conv:local:orbit", "paneName":"Auth refactor", "label":"Auth refactor", "agentKind":"codex",
		"attention":"working", "freshness":"live", "changedAt":1_700_000_000_000, "snippet":"Terminal title",
		"plan":{"done":2, "total":5, "current":"Audit tokens"}, "contextPercent":54, "modelLabel":"gpt"}


func test_update_is_the_large_borderless_main_text_without_desk_metadata() -> void:
	var view := _make_viewport()
	var screen := IdleScreen.new()
	view.add_child(screen)
	check(IdleScreen.PAPER == TerminalView.PAPER, "terminal paper background")
	check(screen.get_child_count() == 0, "one card without extra nodes")
	screen.show_agent(_working(), false)
	check(screen.text == "Audit tokens" and screen.alert == "", "current plan step until an update arrives")
	var shown := " ".join(screen.lines)
	for routine: String in ["AUTH REFACTOR", "Auth refactor", "WORKING", "Working", "54", "gpt", "Terminal title", "2/5"]:
		check(routine not in shown, "no routine desk metadata on glass: " + routine)
	screen.show_preview("  Checking\tthe \u001b[1mlayout\u001b[0m\nnow  ", "git diff")
	check(screen.text == "Checking the layout now" and screen.command == "git diff", "sanitized update and command")
	check(screen.lines == PackedStringArray(["Checking the layout now"]) or screen.lines.size() == 2, "short updates stay whole")
	var wide := "W".repeat(520)
	screen.show_preview(wide + "!", "bun test")
	check(screen.text == wide, "clip the 521st character")
	check(screen.lines.size() == 9, "wide replies stop at nine lines even without an alert")
	check(screen.lines[-1].ends_with("…"), "ellipsis instead of shrinking")
	var font := IdleScreen.text_font()
	for line in screen.lines:
		check(font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, IdleScreen.MAIN_SIZE).x <= IdleScreen.TEXT_WIDTH,
			"every line fits the borderless width at full size")
	for label: String in ["Read file", "Edit file", "Search files", "Web search", "1 tool call", "9999 tool calls", "1 command", "6 commands",
		"Running tests", "Checking CI", "Building", "Installing dependencies", "Checking the code", "Reviewing changes",
		"Committing changes", "Working in git", "Checking GitHub", "Searching the code", "Making a web request",
		"Running a script", "Running a command", "Read web page", "Update plan", "Use a helper"]:
		screen.show_preview("", label)
		check(screen.command == label, "fixed action labels survive without prose")
	for command: Variant in ["rm -rf /", "git diff --output=/tmp/x", "curl https://x", 42, "bun test\nrm",
			"Read file private", "0 tool calls", "1 tool calls", "10000 tool calls", "3 tool calls · Ran private", "0 commands", "1 commands", "Ran 6 commands"]:
		screen.show_preview("Safe", command)
		check(screen.command == "", "reject unsafe commands on glass: %s" % command)
	screen.show_preview("", "")
	check(screen.text == "Audit tokens" and screen.command == "", "fallback returns when the preview clears")
	view.free()


func test_live_reply_stays_in_place_when_alert_and_command_toggle() -> void:
	var view := _make_viewport()
	var screen := IdleScreen.new()
	view.add_child(screen)
	var agent := _working()
	screen.show_agent(agent, false)
	var top := (view.size.y - 9 * IdleScreen.LINE_STEP) / 2.0
	for answer: String in ["Checking the layout and the jump shortcut on both large and small screens.", "W".repeat(520)]:
		screen.show_preview(answer, "")
		var wrapped := screen.lines.duplicate()
		check(screen.body_top() == top, "reserve the top band even without an alert")
		for pending: bool in [true, false]:
			agent.pendingPrompt = pending
			screen.show_agent(agent, false)
			for action: String in ["", "git diff", "Read file", ""]:
				screen.show_preview("", action, true)
				check(screen.alert.is_empty() != pending and screen.command == action, "toggle both bands")
				check(screen.body_top() == top and screen.lines == wrapped, "bands never move or rewrap the reply")
	view.free()


func test_nine_message_lines_fit_between_alert_and_command() -> void:
	var view := _make_viewport()
	var screen := IdleScreen.new()
	view.add_child(screen)
	screen.show_agent(_working().merged({"attention":"done", "finish":{"id":1}}, true), false)
	var answer := "I fixed the list filter so it still fits in the small title bar. It is easier to tell which list is active, " + \
		"even if the title is long. I tried it in the little window first, then in the full view. I also added a test for the filter shortcut. " + \
		"It still works after the list is empty. The desk screen now wraps longer replies cleanly across nine lines with balanced breathing room, " + \
		"so multi-paragraph updates stay easy to scan from across the room. All checks and tests passed on main, and this new layout is ready to ship."
	screen.show_preview(answer, "git diff")
	var font := IdleScreen.text_font()
	check(screen.alert == "Finished" and screen.command == "git diff", "both bands present")
	check(screen.text.length() == 520 and screen.text == answer, "keep all 520 characters")
	check(screen.lines.size() == 9 and " ".join(screen.lines) == answer, "nine lines fit the full reply between both bands")
	check(IdleScreen.MAIN_SIZE == 64 and IdleScreen.ALERT_SIZE == 52 and IdleScreen.COMMAND_SIZE == 56, "scaled preview typography")
	check(screen.body_top() - IdleScreen.BAND >= 72, "keep the top margin above the alert")
	check(screen.body_top() + screen.lines.size() * IdleScreen.LINE_STEP + IdleScreen.BAND <= view.size.y - 72,
		"keep the bottom margin below the command")
	# Drawn glyph extents around each baseline, as offsets from IdleScreen._draw.
	var message := _ink(font, IdleScreen.MAIN_SIZE, "Hdklbfgjpqy")
	var alert := _ink(font, IdleScreen.ALERT_SIZE, "Finished")
	var shell := _ink(IdleScreen._mono_font(), IdleScreen.COMMAND_SIZE, "$ git diff")
	# Eight canvas units leave two pixels of clearance on the 480x270 glass.
	check(message.y - message.x + 8 <= IdleScreen.LINE_STEP, "adjacent message lines do not overlap")
	check(IdleScreen.ALERT_BASELINE + alert.y + 8 <= IdleScreen.BAND + IdleScreen.MAIN_BASELINE + message.x, "first line clears the alert")
	check(IdleScreen.MAIN_BASELINE + message.y + 8 <= IdleScreen.LINE_STEP + IdleScreen.COMMAND_BASELINE + shell.x, "last line clears the command")
	view.free()


func _ink(font: Font, size: int, text: String) -> Vector2:
	var ts := TextServerManager.get_primary_interface()
	var shaped := ts.create_shaped_text()
	ts.shaped_text_add_string(shaped, text, font.get_rids(), size, font.get_opentype_features())
	var extent := Vector2.ZERO
	for glyph: Dictionary in ts.shaped_text_get_glyphs(shaped):
		var rid: RID = glyph["font_rid"]
		var index: int = glyph["index"]
		var top := ts.font_get_glyph_offset(rid, Vector2i(size, 0), index).y
		extent = Vector2(minf(extent.x, top), maxf(extent.y, top + ts.font_get_glyph_size(rid, Vector2i(size, 0), index).y))
	ts.free_rid(shaped)
	return extent


func test_alerts_and_graceful_fallbacks_never_invent_work() -> void:
	var view := _make_viewport()
	var screen := IdleScreen.new()
	view.add_child(screen)
	var agent := _working()
	agent.plan.current = "x".repeat(161)
	screen.show_agent(agent, false)
	check(screen.text == "x".repeat(160), "plan fallback keeps the roster limit")
	screen.show_preview("Live update", "git status")
	agent.pendingPrompt = true
	screen.show_agent(agent, false)
	check(screen.alert == "Approval pending" and screen.text == "Live update", "approval alert above the update")
	agent.pendingPrompt = false
	agent.attention = "blocked"
	screen.show_agent(agent, false)
	check(screen.alert == "Needs input", "blocked asks for input")
	agent.attention = "failed"
	screen.show_agent(agent, false)
	check(screen.alert == "Failed", "failure is actionable")
	agent.attention = "done"
	agent.finish = {"id":1}
	screen.show_agent(agent, false)
	check(screen.alert == "Finished", "unseen finish")
	agent.finishSeen = true
	screen.show_agent(agent, false)
	check(screen.alert == "", "seen finish clears")
	screen.show_preview("", "")
	agent.attention = "idle"
	screen.show_agent(agent, false)
	check(screen.text == "" and screen.command == "", "an idle agent's old plan is not current work")
	screen.show_preview("Previous turn", "git diff")
	var centered := (view.size.y - IdleScreen.LINE_STEP) / 2.0
	screen.show_agent(agent, true)
	check([screen.text, screen.alert, screen.command] == ["Reconnecting", "", ""], "stale hides updates")
	check(screen.body_top() == centered, "center Reconnecting")
	agent.freshness = "away"
	screen.show_agent(agent, false)
	check([screen.text, screen.alert, screen.command] == ["Away", "", ""], "away hides updates")
	check(screen.body_top() == centered, "center Away")
	screen.show_agent({}, false)
	check([screen.text, screen.alert, screen.command] == ["Vacant", "", ""], "vacant desk")
	check(screen.body_top() == centered, "center Vacant")
	view.free()


func test_repaints_only_on_visible_change() -> void:
	var view := _make_viewport()
	var screen := IdleScreen.new()
	view.add_child(screen)
	var agent := _working()
	screen.show_agent(agent, false)
	check(view.render_target_update_mode == SubViewport.UPDATE_ONCE, "first agent paints")
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	agent.contextPercent = 80
	agent.modelLabel = "other"
	agent.changedAt += 1
	screen.show_agent(agent, false)
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "invisible metadata needs no paint")
	screen.show_preview("Update", "bun test")
	check(view.render_target_update_mode == SubViewport.UPDATE_ONCE, "new update paints")
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	screen.show_preview("Update", "bun test")
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "same update needs no paint")
	agent.plan.current = "Away"
	screen.show_agent(agent, false)
	screen.show_preview("", "")
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	agent.freshness = "away"
	screen.show_agent(agent, false)
	check(view.render_target_update_mode == SubViewport.UPDATE_ONCE, "recenter an offline label even when the plan text matched")
	view.free()


func test_prompt_header_wraps_to_two_lines_and_keeps_glyph_clearance() -> void:
	var view := _make_viewport()
	var screen := IdleScreen.new()
	view.add_child(screen)
	var now := 1_700_000_180_000
	var agent := _working().merged({"attention":"done", "finish":{"id":1}, "changedAt":1_700_000_000_000}, true)
	screen.show_agent(agent, false, now)
	check(screen.age == "3m ago", "three minutes elapsed formats as 3m ago")
	var answer := "W".repeat(520)
	var one_line_prompt := "Check the layout"
	screen.show_preview(answer, "git diff", false, one_line_prompt)
	check(screen.prompt == one_line_prompt, "store cleaned prompt")
	check(screen.prompt_lines.size() == 1 and screen.prompt_lines[0] == "› Check the layout", "one-line prompt gets chevron prefix")
	check(screen.lines.size() == 8 and screen.lines[-1].ends_with("…"), "one-line prompt leaves eight reply lines")
	var long_prompt := "Can you check why the login redirect loop happens after refreshing the session token on both desktop and mobile browsers, and add a regression test covering the expired refresh cookie path?"
	screen.show_preview(answer, "git diff", false, long_prompt)
	check(screen.prompt.length() == long_prompt.length(), "prompt within 200 chars stays whole")
	check(screen.prompt_lines.size() == 2 and screen.prompt_lines[0].begins_with("› ") and screen.prompt_lines[-1].ends_with("…"),
		"long prompt wraps to at most two lines with ellipsis")
	check(screen.lines.size() == 7 and screen.lines[-1].ends_with("…"), "two-line prompt leaves seven reply lines")
	var clipped := "p".repeat(205)
	screen.show_preview("Short reply", "", false, clipped)
	check(screen.prompt == "p".repeat(200), "clip prompt past 200 characters")
	# Action expiry keeps both reply and prompt.
	screen.show_preview("", "", true)
	check(screen.text == "Short reply" and screen.prompt == "p".repeat(200) and screen.command == "", "keep_reply preserves prompt on action expiry")
	var font := IdleScreen.text_font()
	for pline in screen.prompt_lines:
		check(font.get_string_size(pline, HORIZONTAL_ALIGNMENT_LEFT, -1, IdleScreen.PROMPT_SIZE).x <= IdleScreen.TEXT_WIDTH,
			"every prompt line fits the borderless width")
	var prompt_ink := _ink(font, IdleScreen.PROMPT_SIZE, "› Hdklbfgjpqy")
	var message_ink := _ink(font, IdleScreen.MAIN_SIZE, "Hdklbfgjpqy")
	var alert_ink := _ink(font, IdleScreen.ALERT_SIZE, "Finished")
	var shell_ink := _ink(IdleScreen._mono_font(), IdleScreen.COMMAND_SIZE, "$ git diff")
	check(prompt_ink.y - prompt_ink.x + 6 <= IdleScreen.PROMPT_STEP, "adjacent prompt lines do not overlap")
	check(IdleScreen.ALERT_BASELINE + alert_ink.y + 8 <= IdleScreen.BAND + IdleScreen.PROMPT_BASELINE + prompt_ink.x,
		"first prompt line clears the alert band")
	var prompt_bottom := 2 * IdleScreen.PROMPT_STEP - IdleScreen.PROMPT_STEP + IdleScreen.PROMPT_BASELINE + prompt_ink.y
	var reply_first_top := screen.prompt_block_height(2) + IdleScreen.MAIN_BASELINE + message_ink.x
	check(prompt_bottom + 8 <= reply_first_top, "reply clears the two-line prompt block")
	var reply_last_bottom := screen.prompt_block_height(2) + 6 * IdleScreen.LINE_STEP + IdleScreen.MAIN_BASELINE + message_ink.y
	check(reply_last_bottom + 8 <= IdleScreen.BODY_HEIGHT + IdleScreen.COMMAND_BASELINE + shell_ink.x,
		"seventh reply line clears the command band")
	view.free()


func test_age_formatting_and_repaint_boundaries() -> void:
	var view := _make_viewport()
	var screen := IdleScreen.new()
	view.add_child(screen)
	check(IdleScreen.format_age(-5000) == "just now", "negative clock skew clamps to just now")
	check(IdleScreen.format_age(0) == "just now", "zero ms is just now")
	check(IdleScreen.format_age(59_999) == "just now", "under one minute is just now")
	check(IdleScreen.format_age(60_000) == "1m ago", "one minute")
	check(IdleScreen.format_age(59 * 60_000) == "59m ago", "fifty-nine minutes")
	check(IdleScreen.format_age(60 * 60_000) == "1h ago", "one hour")
	check(IdleScreen.format_age(23 * 3600_000) == "23h ago", "twenty-three hours")
	check(IdleScreen.format_age(24 * 3600_000) == "1d ago", "one day")
	var base := 1_700_000_000_000
	var agent := _working().merged({"changedAt":base}, true)
	screen.show_agent(agent, false, base + 20_000)
	check(screen.age == "just now", "live agent starts with just now")
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	screen.refresh_age(base + 45_000)
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "same minute triggers no repaint")
	screen.refresh_age(base + 65_000)
	check(screen.age == "1m ago" and view.render_target_update_mode == SubViewport.UPDATE_ONCE, "minute rollover updates age and repaints")
	screen.show_agent(agent, true, base + 120_000)
	check(screen.age == "" and screen.prompt == "", "stale clears age and prompt")
	agent.erase("changedAt")
	screen.show_agent(agent, false, base + 120_000)
	check(screen.age == "", "missing changedAt leaves age empty")
	view.free()


func test_working_layout_shows_request_note_steps_and_elapsed_time() -> void:
	var view := _make_viewport()
	var screen := IdleScreen.new()
	view.add_child(screen)
	var now := 1_700_000_720_000
	var agent := _working().merged({"plan":null}, true)
	var steps := ["Reading ui/menu.gd", "Editing ui/menu.gd", "Running tests"]
	screen.show_agent(agent, false, now)
	screen.show_preview("Old answer", "git diff", false, "Old request")
	check(not screen.working and screen.alert == "", "keep the resting layout until the turn's first read")
	screen.show_preview("", "git diff", false, "Fix the menu", {"since":now - 60_000.0, "steps":steps})
	check(screen.working and screen.alert == "Working" and screen.age == "1m", "status and time on this request")
	check(screen.prompt_lines == PackedStringArray(["Fix the menu"]) and screen.text == "" and screen.lines.is_empty(),
		"the request leads without a chevron or an older answer")
	check(Array(screen.steps) == steps and screen.command == "", "plain steps replace the command")
	screen.show_preview("", "", true)
	check(screen.working and Array(screen.steps) == steps, "action expiry keeps the current step")
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	screen.refresh_age(now + 50_000)
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "same minute triggers no repaint")
	screen.refresh_age(now + 65 * 60_000)
	check(screen.age == "1h 6m" and view.render_target_update_mode == SubViewport.UPDATE_ONCE, "elapsed time advances")
	agent.pendingPrompt = true
	screen.show_agent(agent, false, now)
	check(screen.working and screen.alert == "Approval pending" and screen.age == "12m ago", "an alert says how long it has waited")
	agent.pendingPrompt = false
	agent.attention = "done"
	agent.finish = {"id":1}
	screen.show_agent(agent, false, now)
	check(not screen.working and screen.alert == "Finished" and screen.steps.is_empty() and screen.prompt_lines[0] == "› Fix the menu",
		"rest returns to the reply layout")
	agent.attention = "working"
	screen.show_preview("", "", false, "Fix the menu", {"steps":["Running tests\u001b[1m", 7, ""]})
	screen.show_agent(agent, false, now)
	check(Array(screen.steps) == ["Running tests"] and screen.age == "12m", "clean steps, and the status time when the turn has none")
	agent.plan = {"done":1, "total":2, "current":"Audit tokens"}
	screen.show_agent(agent, false, now)
	check(screen.text == "Audit tokens", "the plan step stands in for a missing note")
	screen.show_agent(agent, true, now)
	check(not screen.working and screen.text == "Reconnecting" and screen.steps.is_empty(), "stale hides the work")
	view.free()


func test_working_layout_never_overlaps_or_leaves_the_glass() -> void:
	var view := _make_viewport()
	var screen := IdleScreen.new()
	view.add_child(screen)
	screen.show_agent(_working(), false)
	var font := IdleScreen.text_font()
	var request := _ink(font, IdleScreen.MAIN_SIZE, "Hdklbfgjpqy")
	var note := _ink(font, IdleScreen.NOTE_SIZE, "Hdklbfgjpqy")
	var step := _ink(font, IdleScreen.STEP_SIZE, "Hdklbfgjpqy")
	for wanted: String in ["", "Fix it", "request words ".repeat(14)]:
		for said: String in ["Short note", "note words ".repeat(47)]:
			for count in 4:
				var steps := ["Editing presentation/" + "w".repeat(59), "Running tests", "Reviewing changes"].slice(0, count)
				screen.show_preview(said, "", false, wanted, {"steps":steps})
				var request_bottom := screen.body_top() + (screen.prompt_lines.size() - 1) * IdleScreen.LINE_STEP + IdleScreen.MAIN_BASELINE + request.y
				var note_bottom := screen.note_top() + (screen.lines.size() - 1) * IdleScreen.NOTE_STEP + IdleScreen.NOTE_BASELINE + note.y
				check(screen.prompt_lines.size() <= 3 and screen.lines.size() >= 1, "both the request and the note get room")
				if wanted:
					check(request_bottom + 8 <= screen.note_top() + IdleScreen.NOTE_BASELINE + note.x, "note clears the request")
				if count:
					check(note_bottom + 8 <= screen.step_baseline(0) + step.x, "steps clear the note")
				check(maxf(note_bottom, screen.step_baseline(count - 1) + step.y if count else 0.0) <= view.size.y - 72, "keep the bottom margin")
	for line in screen.lines:
		check(font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, IdleScreen.NOTE_SIZE).x <= IdleScreen.TEXT_WIDTH, "note lines fit")
	# Alone, the longest request grows to fill the glass above the steps.
	screen.show_agent(_working().merged({"plan":null}, true), false)
	var solo := _ink(font, IdleScreen.SOLO_SIZE, "Hdklbfgjpqy")
	var heading := _ink(font, IdleScreen.ALERT_SIZE, "Working")
	check(IdleScreen.ALERT_BASELINE + heading.y + 8 <= IdleScreen.BAND + IdleScreen.SOLO_BASELINE + solo.x, "the large request clears the status")
	check(solo.y - solo.x + 8 <= IdleScreen.SOLO_STEP, "large lines do not overlap")
	for count in 4:
		screen.show_preview("", "", false, "request words ".repeat(14), {"steps":["Editing", "Running tests", "Reviewing changes"].slice(0, count)})
		var solo_bottom := screen.body_top() + (screen.prompt_lines.size() - 1) * IdleScreen.SOLO_STEP + IdleScreen.SOLO_BASELINE + solo.y
		check(screen.prompt_lines.size() >= 5 and solo_bottom + 8 <= (screen.step_baseline(0) + step.x if count else view.size.y - 72.0),
			"the large request stays above the steps")
	view.free()


func test_deferred_agent_update_waits_for_preview_only_when_online() -> void:
	var view := _make_viewport()
	var screen := IdleScreen.new()
	view.add_child(screen)
	var now := 1_700_000_060_000
	screen.show_agent(_working(), false, now, true)
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"deferred online show_agent skips the intermediate repaint before show_preview")
	screen.show_preview("Ready for review", "git diff")
	check(view.render_target_update_mode == SubViewport.UPDATE_ONCE and screen.text == "Ready for review",
		"subsequent show_preview applies and repaints once")
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	screen.show_agent({}, false, now, true)
	check(view.render_target_update_mode == SubViewport.UPDATE_ONCE and screen.text == "Vacant",
		"offline show_agent still applies immediately even with defer_apply")
	view.free()
