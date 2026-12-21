extends RefCounted

# Coordinates in the face of each case: +X along the shelf, +Z out into the room.
# V marks the turned pieces from the GLB. Keep their cells clear, including on
# the reverse and the west copy made by wings.gd.
const WEST := [".V....", "..sV.s", "V....V", ".sVs..", "....V.", "sV.s.s"]
const EAST := [".V....", "s..Vs.", "V....V", ".sV..s", "....V.", "sVs.s."]
const PAGES := Rect2(18, 1866, 760, 171)
const UP := Vector3.UP
const BACK := Vector3.BACK
const RIGHT := Vector3.RIGHT
var _rng := RandomNumberGenerator.new()
var _tool := SurfaceTool.new()
var _frame: Transform3D
var _tone: float
var _recent: Array[int] = []


func build(studio: Node, materials: Dictionary[String, Material]) -> void:
	_rng.seed = 4129
	var books := studio.get_node("Books") as MeshInstance3D
	var cases: Array[Transform3D] = [
		Transform3D(Basis(UP, -PI/2), Vector3(16.425, 0, -1.32)),
		Transform3D(Basis(UP, PI/2), Vector3(-17.935, 0, -0.56)),
		Transform3D(Basis(UP, -PI/2), Vector3(-19.065, 0, -0.56)),
		Transform3D(Basis(UP, PI/2), Vector3(-28.735, 0, -1.16))]
	var result := ArrayMesh.new()
	var finish := (materials["wine"] as StandardMaterial3D).duplicate() as StandardMaterial3D
	finish.resource_name = "Editions"
	finish.albedo_color = Color.WHITE
	finish.vertex_color_use_as_albedo = true
	finish.uv1_scale = Vector3.ONE
	finish.rim_enabled = false
	finish.albedo_texture = preload("res://worlds/meridian/bindings_color.res")
	finish.roughness_texture = finish.albedo_texture
	finish.normal_texture = preload("res://worlds/meridian/bindings_normal.res")
	_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tool.set_material(finish)
	for i in cases.size():
		_fill(cases[i], i)
	_tables(studio.get_node("Salon") as MeshInstance3D, finish)
	_tool.index()
	_tool.generate_tangents()
	_tool.commit(result)
	_pottery(books.mesh, cases, materials, result)
	books.mesh = result


func _fill(face: Transform3D, index: int) -> void:
	var layout := EAST if index == 0 else WEST
	for row in 6:
		var base := 0.806 if row == 0 else 1.309 + (row-1)*0.486
		for column in 6:
			var bay := face.translated_local(Vector3((column-2.5)*0.76, base, 0))
			match layout[row][column]:
				"s": _stack(bay)
				".": _row(bay, (row+column+index)%4 == 0)


func _pottery(source: Mesh, cases: Array[Transform3D], materials: Dictionary[String, Material], result: ArrayMesh) -> void:
	# Use the gallery's four named finishes on the ceramic collection.
	var glazes := {"bronze": "ink", "cream": "paper", "rust": "wine", "jade": "sage"}
	for surface in source.get_surface_count():
		var key := source.surface_get_material(surface).resource_name
		if key not in glazes:
			continue
		var arrays := source.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var keep := PackedInt32Array()
		for k in range(0, indices.size(), 3):
			var p := vertices[indices[k]]
			for i in cases.size():
				var local := p * cases[i]
				if local.z < -0.4 or local.z > 0:
					continue
				var layout := EAST if i == 0 else WEST
				var row := floori((local.y-0.8)/0.486)
				if layout[row][floori(3+local.x/0.76)] == "V":
					keep.append_array(indices.slice(k, k+3))
		arrays[Mesh.ARRAY_INDEX] = keep
		var pottery := SurfaceTool.new()
		pottery.create_from_arrays(arrays)
		pottery.deindex()
		pottery.index()
		pottery.set_material(materials[glazes[key]])
		pottery.commit(result)


func _row(bay: Transform3D, lean: bool) -> void:
	var x := _rng.randf_range(-0.35, -0.295)
	var limit := _rng.randf_range(0.07, 0.14) if lean else _rng.randf_range(0.125, 0.33)
	var height := 0.0
	var front := -0.05
	while x < limit:
		var width := _rng.randf_range(0.031, 0.067)
		if x+width > (0.19 if lean else 0.35):
			break
		height = _rng.randf_range(0.224, 0.365)
		front = _rng.randf_range(-0.084, -0.022)
		_frame = bay.translated_local(Vector3(x+width/2, height/2, front))
		_book(width, height, height*0.69)
		x += width + 0.001
	if lean:
		# Pivot on the lower left corner, with the upper left resting on the last book.
		var tilt := _rng.randf_range(0.18, 0.34)
		height *= 0.92
		_frame = bay.translated_local(Vector3(x-0.001+height*sin(tilt), 0, front-0.008))
		_frame = _frame.rotated_local(BACK, tilt).translated_local(Vector3(0.022, height/2, 0))
		_book(0.044, height, height*0.71)


func _stack(bay: Transform3D) -> void:
	# Reserve 22 cm either side of the offset for the rotated folio.
	var x := _rng.randf_range(-0.105, 0.105)
	var base := 0.0
	var pages_out := _rng.randf() < 0.42
	for i in _rng.randi_range(2, 5):
		var width := _rng.randf_range(0.033, 0.059)
		var at := Vector3(x+_rng.randf_range(-0.025, 0.025), base+width/2, -0.20)
		var yaw := _rng.randf_range(-0.14, 0.14) + (PI if pages_out else 0.0)
		var length := 0.39-i*0.027+_rng.randf_range(-0.012, 0.012)
		_frame = bay.translated_local(at).rotated_local(UP, yaw).rotated_local(BACK, PI/2)
		_frame = _frame.translated_local(BACK*length*0.35)
		_book(width, length, length*0.7)
		base += width


func _tables(salon: MeshInstance3D, finish: Material) -> void:
	# The three static page blocks keep their original baked islands. Wrap the
	# boards and rounded bindings around them in the dynamic Books batch.
	var mesh := ArrayMesh.new()
	mesh.lightmap_size_hint = salon.mesh.lightmap_size_hint
	for surface in salon.mesh.get_surface_count():
		var original := salon.mesh.surface_get_material(surface)
		var arrays := salon.mesh.surface_get_arrays(surface)
		var layer := ["jade", "cream", "rust"].find(original.resource_name)
		if layer < 0:
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_material(surface, original)
			continue
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		for start in range(0, vertices.size(), 24):
			var center := (vertices[start]+vertices[start+21])/2
			var pose := Transform3D(Basis(UP, 0.19*layer), center)
			for k in range(start, start+24):
				var local := vertices[k] * pose
				uv[k] = (PAGES.position + Vector2((local.x+local.z+0.26)*1400, (0.021-local.y)*4050))/2048
			_frame = pose.rotated_local(BACK, PI/2).translated_local(BACK*0.116)
			_book(0.044, 0.292, 0.231, true)
		arrays[Mesh.ARRAY_TEX_UV] = uv
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(surface, finish)
	salon.mesh = mesh


func _book(width: float, height: float, depth: float, table := false) -> void:
	var edition := _rng.randi_range(0, 47)
	while edition in _recent:
		edition = _rng.randi_range(0, 47)
	_recent.append(edition)
	if _recent.size() > 28:
		_recent.pop_front()
	_tone = _rng.randf_range(0.72, 1.0)
	var spine := Vector2(edition%4*512+10, floori(edition/4.0)*96+10)
	var board := Vector2(edition%8*256+10, 1162+(edition%16/8)*352)
	var cover := Rect2(board, Vector2(236, 332))
	var edge := Rect2(board+Vector2(23, 27), Vector2(7, 270))
	var h := UP*height
	var w := RIGHT*width
	var d := BACK*(depth-0.005)
	# Each 42 mm static block has only 2 mm of clearance to the next one.
	var lip := RIGHT*(0.001 if table else 0.003)
	var corner := (w+h)/2 - BACK*0.005
	# Turn the spine into both boards, shading the hinge and the rubbed shoulders.
	var arc: Array[float] = [0.0, 0.085, 0.5, 0.915, 1.0]
	var a := corner
	for i in range(1, arc.size()):
		var t: float = arc[i]
		var last: float = arc[i-1]
		var b := corner - w*t + BACK*0.005*sqrt(4*t*(1-t))
		_quad(a, -h, b-a, Rect2(spine+Vector2(0, last*76), Vector2(492, (t-last)*76)))
		a = b
	for side: int in [-1, 1]:
		var start := corner - (w if side == -1 else Vector3.ZERO)
		_quad(start - (d if side == -1 else Vector3.ZERO), -d*side, -h, cover, 0.74)
		var rim := start + (lip if side == -1 else Vector3.ZERO)
		_quad(rim, -lip, -d, edge)
		_quad(rim-h-d, -lip, d, edge)
		_quad(rim-d, -lip, -h, edge)
	if not table:
		var pages := w-2*lip
		var top := corner-lip-UP*0.004
		var block := d-BACK*0.005
		_quad(top-block, block, -pages, PAGES)
		_quad(top-h+UP*0.008, -block, -pages, PAGES)
		_quad(top-block-pages, -h+UP*0.008, pages, PAGES)


func _quad(a: Vector3, u: Vector3, v: Vector3, patch: Rect2, shade := 1.0) -> void:
	var normal := _frame.basis * v.cross(u).normalized()
	for p: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.ZERO, Vector2.ONE, Vector2.DOWN]:
		_tool.set_uv((patch.position+patch.size*p)/2048)
		_tool.set_normal(normal)
		var point := a+u*p.x+v*p.y
		var value := _tone*shade
		if _frame.basis.y.y > 0.9 and point.y < 0:
			value *= 0.72
		_tool.set_color(Color(value, value, value))
		_tool.add_vertex(_frame * point)
