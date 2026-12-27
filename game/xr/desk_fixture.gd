extends RefCounted

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const COLS := 36


static func mount(user: Node3D, station: Binder.Station, session: SessionState) -> void:
	var desk := station.desk
	var stool := desk.get_node("seat_guest") as Node3D
	user.global_transform = Transform3D(desk.global_basis, stool.global_position)
	user.global_position.y = desk.global_position.y
	station.cues.apply({"key":"fixture", "species":"sheep", "attention":"idle"}, false, session.reduced_motion)
	var lines := ["", "    MERIDIAN    /    TYPE CHECK", "", "      STILL            LEAN", ""]
	for i in 5:
		lines.append("    %d  %s         %s" % [i + 1, _sample(), _sample()])
	lines.append("")
	var cells := []
	for line: String in lines:
		for ch in line.rpad(COLS):
			cells.append({"text":ch, "width":1, "flags":0, "fg":null, "bg":null})
	session.terminal_view.mount(desk.get_node("monitor_surface") as MeshInstance3D)
	session.terminal_view.receive({"type":"desk.terminal.grid", "seq":1, "cols":COLS,
		"rows":lines.size(), "cells":cells, "cursor":{"visible":false, "x":0, "y":0}})
	# The normal monitor reserves at least 140 columns for a live PTY.
	session.terminal_view.frame_monitor(7)


static func _sample() -> String:
	var glyphs := ["0", "O", "1", "l", "I", "8", "B"]
	glyphs.shuffle()
	return "".join(glyphs)
