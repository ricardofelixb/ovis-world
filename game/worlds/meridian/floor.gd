extends NavigationMesh

# X/Z clearances in metres, including shoulder room. Cut the same edges on
# adjacent faces so the funnel can walk straight through the open bays.
const BLOCKS := [
	Rect2(-7, -3, 4.5, 5.75), Rect2(-2.5, -1, 0.75, 2.25), # salon
	Rect2(-3.5, -4.75, 2, 2), Rect2(-1.75, -4.25, 3.5, 1.5), # olive, board
	Rect2(1.5, 0.5, 1.75, 1.75), # fern
	Rect2(3.75, -4.75, 3, 2), Rect2(4.5, -2.75, 1.25, 0.5), # desk, guest
	Rect2(7.25, -6.5, 1.75, 1.75), Rect2(7.75, -4.5, 2.25, 4.75), # east bay
	Rect2(9, 0, 1, 1.75), Rect2(-7, 4.75, 6, 1.75), Rect2(1, 4.75, 9, 1.75),
]


func _init() -> void:
	var xs: Array[float] = [-7.0, 10.0]
	var zs: Array[float] = [-6.5, 6.5]
	for block: Rect2 in BLOCKS:
		for edge: Vector2 in [block.position, block.end]:
			if edge.x not in xs:
				xs.append(edge.x)
			if edge.y not in zs:
				zs.append(edge.y)
	xs.sort()
	zs.sort()
	var points := PackedVector3Array()
	for z in zs:
		for x in xs:
			points.append(Vector3(x, 0, z))
	vertices = points
	var stride := xs.size()
	for j in zs.size() - 1:
		for i in stride - 1:
			var corner := Vector2(xs[i], zs[j])
			if not BLOCKS.any(func(block: Rect2) -> bool: return block.has_point(corner)):
				var a := j * stride + i
				add_polygon(PackedInt32Array([a, a + 1, a + stride + 1, a + stride]))


static func surface(point: Vector3) -> String:
	var p := Vector2(point.x, point.z)
	if Rect2(-6.83, -2.175, 4.86, 4.39).has_point(p) or Rect2(7.67, -4.895, 2.56, 4.55).has_point(p):
		return "rug"
	return "travertine" if p.y > 4.7 else "oak"
