extends "res://tests/case.gd"

const Board = preload("res://core/presentation/operations_board.gd")


func test_page_call_and_real_changes_only() -> void:
	var b := Board.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(b)
	var calls: Array[String] = []
	var flips: Array[int] = []
	b.called.connect(func(key: String) -> void: calls.append(key))
	b.flipped.connect(func() -> void: flips.append(1))
	var rows := {}
	for n in 50:
		rows[str(n)] = {"machineId":"remote", "label":"Ada", "attention":"idle", "changedAt":1000}
	var now := 121000
	b.update(rows, {}, 0, 0, false, now)
	b.move(49)
	b.activate()
	check(calls == ["49"], "the last remote agent can be called")
	check(flips.is_empty(), "opening and paging are silent")
	rows["49"].attention = "done"
	for i in 2:
		b.update(rows, {}, 1, 2, false, now)
	check(flips == [1], "a changed flap, not a heartbeat")
	check(b.news.contains("ADA SHIPPED 2M") and b.news.contains("2 HELPERS AT WORK"), "real news")
	check(b.header == "NEED YOU 1", "attention header")
	b.update(rows, {}, 1, 0, true, now + 21600000)
	check(b.header == "RECONNECTING" and not b.news.contains("SHIPPED"), "stale header and six hour expiry")
	b.free()
