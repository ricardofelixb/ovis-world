extends "res://tests/case.gd"

const Pointer = preload("res://core/interaction/pointer.gd")
const Interactable = preload("res://core/interaction/interactable.gd")


func test_devices_share_activation_and_reading_order() -> void:
	var pointer := Pointer.new()
	var a := Interactable.new(Vector3(0, 0, -5), Vector3.ONE)
	var b := Interactable.new(Vector3(0, 0, -2), Vector3.ONE)
	pointer.targets.assign([a, b])
	var events: Array[String] = []
	a.hovered.connect(func() -> void: events.append("over"))
	a.unhovered.connect(func() -> void: events.append("out"))
	b.activated.connect(func() -> void: events.append("activate"))
	b.focused.connect(func() -> void: events.append("focus"))
	b.unfocused.connect(func() -> void: events.append("leave"))
	pointer.cycle(1)
	check(pointer.current == a, "first Tab selects the desk")
	pointer.cycle(-1)
	pointer.activate()
	pointer.focus(b)
	pointer.focus(b)
	pointer.focus(null)
	check(events == ["over", "out", "activate", "focus", "leave"], "one signal per transition")
	check(pointer.hit(Vector3.ZERO, Vector3.FORWARD) == b, "nearest target occludes the far one")
	check(pointer.hit(Vector3.ZERO, Vector3.UP) == null, "empty space")
