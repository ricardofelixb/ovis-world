extends RefCounted

# Coordinates in the face of each case: +X along the shelf, +Z out into the room.
# V marks the turned pieces from the GLB. Keep their cells clear, including on
# the reverse and the west copy made by wings.gd.
const WEST := [".V....", "..sV.s", "V....V", ".sVs..", "....V.", "sV.s.s"]
const EAST := [".V....", "s..Vs.", "V....V", ".sV..s", "....V.", "sVs.s."]
const PAGES := Rect2(18, 1866, 760, 171)
const BAY_PITCH := 0.76
const ROW_STEP := 0.486
const UP := Vector3.UP
const BACK := Vector3.BACK
const RIGHT := Vector3.RIGHT
const GLAZES := {"bronze": "ink", "cream": "paper", "rust": "wine", "jade": "sage"}

var _rng := RandomNumberGenerator.new()
var _tool := SurfaceTool.new()
var _frame: Transform3D
var _tone: float
var _recent: Array[int] = []


static func editions_material(base: StandardMaterial3D) -> StandardMaterial3D:
	var finish := base.duplicate() as StandardMaterial3D
	finish.resource_name = "Editions"
	finish.albedo_color = Color.WHITE
	finish.vertex_color_use_as_albedo = true
	finish.uv1_scale = Vector3.ONE
	finish.rim_enabled = false
	finish.albedo_texture = preload("res://decor/furniture/bindings_color.res")
	finish.roughness_texture = finish.albedo_texture
	finish.normal_texture = preload("res://decor/furniture/bindings_normal.res")
	return finish


static func shelf_y(row: int) -> float:
	return 0.806 if row == 0 else 1.309 + (row - 1) * ROW_STEP


static func load_meridian_books_mesh() -> Mesh:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var source := ProjectSettings.globalize_path("res://../assets/meridian/studio.glb")
	if doc.append_from_file(source, state) != OK:
		return null
	var studio := doc.generate_scene(state)
	var mesh := (studio.get_node("SM_Books") as MeshInstance3D).mesh
	studio.free()
	return mesh


# Meridian pack path: preserves exact placements, seed, tabletop wrapping, and GLB vases.
func build(studio: Node, materials: Dictionary[String, Material]) -> void:
	_rng.seed = 4129
	var books := studio.get_node("Books") as MeshInstance3D
	var cases: Array[Transform3D] = [
		Transform3D(Basis(UP, -PI/2), Vector3(16.425, 0, -1.32)),
		Transform3D(Basis(UP, PI/2), Vector3(-17.935, 0, -0.56)),
		Transform3D(Basis(UP, -PI/2), Vector3(-19.065, 0, -0.56)),
		Transform3D(Basis(UP, PI/2), Vector3(-28.735, 0, -1.16))]
	var result := ArrayMesh.new()
	var finish := editions_material(materials["wine"] as StandardMaterial3D)
	_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tool.set_material(finish)
	for i in cases.size():
		_fill(cases[i], i, 6, 6, EAST if i == 0 else WEST, 0.41)
	_tables(studio.get_node("Salon") as MeshInstance3D, finish)
	_tool.index()
	_tool.generate_tangents()
	_tool.commit(result)
	_pottery(books.mesh, cases, materials, result)
	books.mesh = result


# Shared pack path for any world (e.g. Selva).
# Each entry in shelf_specs: {face: Transform3D, bays: int, rows: int, layout: Array[String], depth: float}
# Each entry in tabletop_vignettes: {pos: Vector3, yaw?: float, books?: int, book_offset?: Vector3, vase_offset?: Vector3, vase_index?: int}
func build_mounted(
	root: Node,
	shelf_specs: Array[Dictionary],
	materials: Dictionary[String, Material],
	meridian_books_mesh: Mesh,
	salon: MeshInstance3D = null,
	table_book_poses: Array[Dictionary] = [],
	seed_value := 4129,
	tabletop_vignettes: Array[Dictionary] = []
) -> MeshInstance3D:
	_rng.seed = seed_value
	_recent.clear()
	var finish := editions_material(materials["wine"] as StandardMaterial3D)
	var result := ArrayMesh.new()
	_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tool.set_material(finish)

	var vase_catalog := _extract_vase_catalog(meridian_books_mesh)
	var vase_tools: Dictionary[String, SurfaceTool] = {}

	var vase_idx := 0
	for i in shelf_specs.size():
		var spec: Dictionary = shelf_specs[i]
		var face: Transform3D = spec["face"]
		var bays: int = spec["bays"]
		var rows: int = spec.get("rows", 6)
		var depth: float = spec.get("depth", 0.41)
		var raw_layout: Array = spec.get("layout", _default_layout(bays, rows, i))
		var layout: Array[String] = []
		layout.assign(raw_layout)
		_fill(face, i, bays, rows, layout, depth)
		if not vase_catalog.is_empty():
			for row in rows:
				var base := shelf_y(row)
				var row_str := layout[row % layout.size()]
				for col in bays:
					if row_str[col % row_str.length()] != "V":
						continue
					var entry: Dictionary = vase_catalog[vase_idx % vase_catalog.size()]
					vase_idx += 1
					var glaze_key: String = entry["glaze"]
					var vase_mesh: ArrayMesh = entry["mesh"]
					if glaze_key not in vase_tools:
						var vt := SurfaceTool.new()
						vt.begin(Mesh.PRIMITIVE_TRIANGLES)
						vt.set_material(materials[glaze_key])
						vase_tools[glaze_key] = vt
					var bay_x := (col - (bays - 1) * 0.5) * BAY_PITCH
					var vase_z := -minf(0.205, depth * 0.52)
					var yaw := _rng.randf_range(-PI, PI)
					var xform := face.translated_local(Vector3(bay_x, base, vase_z)).rotated_local(UP, yaw)
					vase_tools[glaze_key].append_from(vase_mesh, 0, xform)

	if salon != null and not table_book_poses.is_empty():
		_wrap_placed_tables(salon, finish, table_book_poses)

	for vig: Dictionary in tabletop_vignettes:
		var tpos: Vector3 = vig["pos"]
		var tyaw: float = vig.get("yaw", 0.0)
		var b_off: Vector3 = vig.get("book_offset", Vector3(-0.14, 0.0, 0.08))
		var v_off: Vector3 = vig.get("vase_offset", Vector3(0.18, 0.0, -0.10))
		var n_books: int = vig.get("books", 3)
		var tpose := Transform3D(Basis(UP, tyaw), tpos)
		var stack_y := 0.0
		for bi in n_books:
			var thickness := 0.036 - bi * 0.003
			var length := 0.305 - bi * 0.028
			var depth := length * 0.78
			var byaw := (bi - 1) * 0.16
			var bpos := b_off + Vector3(0.0, stack_y + thickness * 0.5 + 0.001, 0.0)
			_frame = tpose.translated_local(bpos).rotated_local(UP, byaw).rotated_local(BACK, PI * 0.5)
			_frame = _frame.translated_local(BACK * depth * 0.5)
			_book(thickness, length, depth, false)
			stack_y += thickness + 0.001
		if not vase_catalog.is_empty():
			var vi: int = vig.get("vase_index", vase_idx)
			vase_idx += 1
			var entry: Dictionary = vase_catalog[vi % vase_catalog.size()]
			var glaze_key: String = entry["glaze"]
			var vase_mesh: ArrayMesh = entry["mesh"]
			if glaze_key not in vase_tools:
				var vt := SurfaceTool.new()
				vt.begin(Mesh.PRIMITIVE_TRIANGLES)
				vt.set_material(materials[glaze_key])
				vase_tools[glaze_key] = vt
			var vxform := tpose.translated_local(v_off).rotated_local(UP, tyaw * 0.7)
			vase_tools[glaze_key].append_from(vase_mesh, 0, vxform)

	_tool.index()
	_tool.generate_tangents()
	_tool.commit(result)

	for glaze_key: String in vase_tools:
		var vt := vase_tools[glaze_key]
		vt.index()
		vt.commit(result)

	var books := MeshInstance3D.new()
	books.name = "Books"
	books.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	books.mesh = result
	root.add_child(books)
	books.owner = root
	return books


static func _default_layout(bays: int, rows: int, variant: int) -> Array[String]:
	var src := EAST if variant % 2 == 1 else WEST
	var out: Array[String] = []
	for r in rows:
		var line: String = src[r % src.size()]
		var row_str := ""
		for c in bays:
			row_str += line[(c + variant) % line.length()]
		out.append(row_str)
	return out


func _fill(face: Transform3D, index: int, bays: int, rows: int, layout: Array, depth: float) -> void:
	for row in rows:
		var base := shelf_y(row)
		var row_str: String = layout[row % layout.size()]
		for column in bays:
			var bay := face.translated_local(Vector3((column - (bays - 1) * 0.5) * BAY_PITCH, base, 0))
			match row_str[column % row_str.length()]:
				"s": _stack(bay, depth)
				".": _row(bay, (row + column + index) % 4 == 0, depth)


func _pottery(source: Mesh, cases: Array[Transform3D], materials: Dictionary[String, Material], result: ArrayMesh) -> void:
	# Use the gallery's four named finishes on the ceramic collection.
	for surface in source.get_surface_count():
		var key := source.surface_get_material(surface).resource_name
		if key not in GLAZES:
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
				var row := floori((local.y - 0.8) / ROW_STEP)
				if layout[row][floori(3 + local.x / BAY_PITCH)] == "V":
					keep.append_array(indices.slice(k, k + 3))
		arrays[Mesh.ARRAY_INDEX] = keep
		var pottery := SurfaceTool.new()
		pottery.create_from_arrays(arrays)
		pottery.deindex()
		pottery.index()
		pottery.set_material(materials[GLAZES[key]])
		pottery.commit(result)


# Extract individual lathe-turned ceramic vases from Meridian's raw SM_Books mesh,
# each recentered so its base rests at local (0, 0, 0).
static func _extract_vase_catalog(source: Mesh) -> Array[Dictionary]:
	if source == null:
		return []
	# Raw (pre-wings) East & West bookcase faces in assets/meridian/studio.glb.
	var raw_cases: Array[Transform3D] = [
		Transform3D(Basis(UP, -PI/2), Vector3(10.425, 0, -1.32)),
		Transform3D(Basis(UP, PI/2), Vector3(-7.435, 0, -0.56)),
	]
	var catalog: Array[Dictionary] = []
	for surface in source.get_surface_count():
		var key := source.surface_get_material(surface).resource_name
		if key not in GLAZES:
			continue
		var arrays := source.surface_get_arrays(surface)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		# Keep only triangles inside Meridian's "V" cells, grouped per (case, row, col).
		var buckets: Dictionary[String, PackedInt32Array] = {}
		for k in range(0, indices.size(), 3):
			var p := verts[indices[k]]
			for ci in raw_cases.size():
				var local := p * raw_cases[ci]
				if local.z < -0.4 or local.z > 0.0:
					continue
				var layout := EAST if ci == 0 else WEST
				var row := floori((local.y - 0.8) / ROW_STEP)
				var col := floori(3.0 + local.x / BAY_PITCH)
				if row < 0 or row >= 6 or col < 0 or col >= 6:
					continue
				if layout[row][col] == "V":
					var bkey := "%d_%d_%d" % [ci, row, col]
					if bkey not in buckets:
						buckets[bkey] = PackedInt32Array()
					buckets[bkey].append(indices[k])
					buckets[bkey].append(indices[k + 1])
					buckets[bkey].append(indices[k + 2])
		for bkey: String in buckets:
			var tris := buckets[bkey]
			if tris.size() < 90:
				continue
			var box := AABB(verts[tris[0]], Vector3.ZERO)
			for idx in tris:
				box = box.expand(verts[idx])
			var base_center := Vector3(box.get_center().x, box.position.y, box.get_center().z)
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for idx in tris:
				st.set_normal(norms[idx])
				if not uvs.is_empty():
					st.set_uv(uvs[idx])
				st.add_vertex(verts[idx] - base_center)
			st.index()
			catalog.append({"glaze": GLAZES[key], "mesh": st.commit()})
	return catalog


func _row(bay: Transform3D, lean: bool, shelf_depth := 0.41) -> void:
	var x := _rng.randf_range(-0.35, -0.295)
	var limit := _rng.randf_range(0.07, 0.14) if lean else _rng.randf_range(0.125, 0.33)
	var height := 0.0
	var front := -0.05
	var max_depth := maxf(0.18, shelf_depth - 0.09)
	while x < limit:
		var width := _rng.randf_range(0.031, 0.067)
		if x+width > (0.19 if lean else 0.35):
			break
		height = _rng.randf_range(0.224, 0.365)
		front = _rng.randf_range(-0.084, -0.022)
		_frame = bay.translated_local(Vector3(x+width/2, height/2, front))
		_book(width, height, minf(height*0.69, max_depth))
		x += width + 0.001
	if lean:
		# Pivot on the lower left corner, with the upper left resting on the last book.
		var tilt := _rng.randf_range(0.18, 0.34)
		height *= 0.92
		_frame = bay.translated_local(Vector3(x-0.001+height*sin(tilt), 0, front-0.008))
		_frame = _frame.rotated_local(BACK, tilt).translated_local(Vector3(0.022, height/2, 0))
		_book(0.044, height, minf(height*0.71, max_depth))


func _stack(bay: Transform3D, shelf_depth := 0.41) -> void:
	# Reserve 22 cm either side of the offset for the rotated folio.
	var x := _rng.randf_range(-0.105, 0.105)
	var base := 0.0
	var pages_out := _rng.randf() < 0.42
	var center_z := -minf(0.20, shelf_depth * 0.50)
	var max_len := minf(0.39, (shelf_depth - 0.06) / 0.70)
	for i in _rng.randi_range(2, 5):
		var width := _rng.randf_range(0.033, 0.059)
		var at := Vector3(x+_rng.randf_range(-0.025, 0.025), base+width/2, center_z)
		var yaw := _rng.randf_range(-0.14, 0.14) + (PI if pages_out else 0.0)
		var length := max_len-i*0.027+_rng.randf_range(-0.012, 0.012)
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


func _wrap_placed_tables(salon: MeshInstance3D, finish: Material, table_book_poses: Array[Dictionary]) -> void:
	# Wrap placed tabletop page blocks on rotated tables using exact poses recorded by salon.gd.
	var mesh := ArrayMesh.new()
	mesh.lightmap_size_hint = salon.mesh.lightmap_size_hint
	var by_layer: Dictionary[int, Array] = {0: [], 1: [], 2: []}
	for entry: Dictionary in table_book_poses:
		var layer: int = entry["layer"]
		if layer in by_layer:
			by_layer[layer].append(entry["pose"])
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
		var poses: Array = by_layer[layer]
		var idx := 0
		for start in range(0, vertices.size(), 24):
			var pose: Transform3D
			if idx < poses.size():
				pose = poses[idx]
			else:
				var center := (vertices[start] + vertices[start + 21]) / 2.0
				pose = Transform3D(Basis(UP, 0.19 * layer), center)
			idx += 1
			for k in range(start, mini(start + 24, vertices.size())):
				var local := vertices[k] * pose
				uv[k] = (PAGES.position + Vector2((local.x + local.z + 0.26) * 1400.0, (0.021 - local.y) * 4050.0)) / 2048.0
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
