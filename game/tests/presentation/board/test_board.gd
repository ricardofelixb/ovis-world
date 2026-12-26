extends "res://tests/case.gd"

const Board = preload("res://core/presentation/operations_board.gd")


func test_page_and_real_changes_only() -> void:
	var b := Board.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(b)
	var flips: Array[int] = []
	check(not b.has_signal("called"), "pages cannot call an agent")
	b.flipped.connect(func() -> void: flips.append(1))
	var rows := {}
	for n in 50:
		rows[str(n)] = {"machineId":"remote", "label":"Ada", "attention":"idle", "changedAt":1000}
	rows["0"].needsYou = true
	rows.first = {"parentKey":"0", "machineId":"remote", "attention":"working"}
	rows.second = {"parentKey":"first", "machineId":"remote", "attention":"working"}
	var now := 121000
	var seating := preload("res://core/presentation/seating.gd").new()
	seating.reconcile(rows)
	b.update(rows, {}, seating, false, now)
	check(b._keys.size() == 50, "nested helpers do not fill the last page")
	b.turn_page(-1)
	check(b._cursor == 48, "wrap to last page")
	check(flips.is_empty(), "opening and paging are silent")
	rows[b._keys[49]].attention = "done"
	for i in 2:
		b.update(rows, {}, seating, false, now)
	check(flips == [1], "a changed flap, not a heartbeat")
	check(b.news.contains("ADA SHIPPED 2M") and b.news.contains("2 HELPERS AT WORK"), "real news")
	check(b.header == "NEED YOU 1", "attention header")
	b.update(rows, {}, seating, false, 1000 + 21600000)
	check(not b.news.contains("SHIPPED"), "six hour expiry")
	b.update(rows, {}, seating, true, now)
	check(b.header == "RECONNECTING" and b.news.is_empty(), "stale header and no live news")
	b.free()
