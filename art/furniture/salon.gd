extends RefCounted

# Extracts Meridian's exact sculpted coffee tables, side tables, and brass floor lamps
# from assets/meridian/studio.glb and mounts them cleanly at arbitrary (x, z, yaw) poses
# with configurable finish swaps and non-overlapping UV2 atlas tiling for LightmapGI.
const TABLE_ORIGINS := {
	"coffee_large": Vector3(-4.29, 0.0, -0.04),
	"side_table": Vector3(-5.43, 0.0, -0.473),
	"coffee_medium": Vector3(8.61, 0.0, -2.00),
}
const LAMP_ORIGIN := Vector3(-3.05, 0.0, -1.05)
const BOOK_KEYS := ["jade", "cream", "rust"]


static func load_studio_glb() -> Node:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var source := ProjectSettings.globalize_path("res://../assets/meridian/studio.glb")
	var error := doc.append_from_file(source, state)
	if error != OK:
		push_error("salon.gd: failed to load %s (err %d)" % [source, error])
		return null
	return doc.generate_scene(state)


# Mount Meridian-craft tables and floor lamps onto root.
# table_placements: Array[{kind: "coffee_large"|"coffee_medium"|"side_table", x, z, yaw, books?: bool (default true)}]
# lamp_placements: Array[{x, z, yaw?: float}]
# Returns {salon: MeshInstance3D, bulbs: MeshInstance3D, table_book_poses: Array[Dictionary]}.
static func build_mounted(
	root: Node,
	studio_glb: Node,
	table_placements: Array[Dictionary],
	lamp_placements: Array[Dictionary],
	materials: Dictionary[String, Material],
	lightmap_size := 512
) -> Dictionary:
	var src_salon := (studio_glb.get_node("SM_Salon") as MeshInstance3D).mesh as ArrayMesh
	var src_lamps := (studio_glb.get_node("SM_Lamps") as MeshInstance3D).mesh as ArrayMesh
	var src_bulbs := (studio_glb.get_node("SM_Bulbs") as MeshInstance3D).mesh as ArrayMesh

	var table_catalog := _extract_tables(src_salon)
	var lamp_stem_parts := _extract_near(src_lamps, LAMP_ORIGIN, 0.55, 2.2)
	var lamp_shade_parts := _extract_near(src_bulbs, LAMP_ORIGIN, 0.55, 2.2)

	# Distinct table kinds from studio.glb already share one non-overlapping UV2 atlas,
	# so each unique table kind can share the first slot per pass; repeated tables and
	# each floor lamp receive dedicated tiles.
	var kind_counts: Dictionary[String, int] = {}
	var table_slots: Array[int] = []
	var max_table_slot := -1
	for spec: Dictionary in table_placements:
		var kind: String = spec["kind"]
		var pass_idx: int = kind_counts.get(kind, 0)
		kind_counts[kind] = pass_idx + 1
		table_slots.append(pass_idx)
		max_table_slot = maxi(max_table_slot, pass_idx)
	var table_slot_count := max_table_slot + 1
	var total_static_slots := table_slot_count + lamp_placements.size()
	var grid := maxi(1, ceili(sqrt(float(maxi(1, total_static_slots)))))

	var static_buckets: Dictionary[String, Dictionary] = {}
	var shade_buckets: Dictionary[String, Dictionary] = {}
	var table_book_poses: Array[Dictionary] = []

	for ti in table_placements.size():
		var spec: Dictionary = table_placements[ti]
		var kind: String = spec["kind"]
		var x: float = spec["x"]
		var z: float = spec["z"]
		var yaw: float = spec.get("yaw", 0.0)
		var include_books: bool = spec.get("books", true)
		var pose := Transform3D(Basis(Vector3.UP, yaw), Vector3(x, 0.0, z))
		var tile_uv := _tile_rect(table_slots[ti], grid)
		var parts: Dictionary = table_catalog[kind]
		for key: String in parts:
			var layer := BOOK_KEYS.find(key)
			if layer >= 0 and not include_books:
				continue
			var part_data: Dictionary = parts[key]
			_append_transformed(static_buckets, key, part_data, pose, tile_uv)
			if layer >= 0:
				var local_center: Vector3 = part_data["book_center"]
				var world_center := pose * local_center
				var book_pose := Transform3D(Basis(Vector3.UP, yaw + 0.19 * layer), world_center)
				table_book_poses.append({"layer": layer, "pose": book_pose})

	var slot_idx := table_slot_count
	for spec: Dictionary in lamp_placements:
		var x: float = spec["x"]
		var z: float = spec["z"]
		var yaw: float = spec.get("yaw", 0.0)
		var pose := Transform3D(Basis(Vector3.UP, yaw), Vector3(x, 0.0, z))
		var tile_uv := _tile_rect(slot_idx, grid)
		slot_idx += 1
		for key: String in lamp_stem_parts:
			var stem_part: Dictionary = lamp_stem_parts[key]
			_append_transformed(static_buckets, key, stem_part, pose, tile_uv)
		for key: String in lamp_shade_parts:
			var shade_part: Dictionary = lamp_shade_parts[key]
			_append_transformed(shade_buckets, key, shade_part, pose, Rect2(0, 0, 1, 1))

	var salon_mesh := _commit_buckets(static_buckets, materials, lightmap_size, true)
	var salon := MeshInstance3D.new()
	salon.name = "Salon"
	salon.mesh = salon_mesh
	salon.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	root.add_child(salon)
	salon.owner = root
	salon.create_trimesh_collision()
	for child in salon.find_children("*", "Node", true, false):
		child.owner = root

	var bulbs: MeshInstance3D = null
	if not shade_buckets.is_empty():
		var bulbs_mesh := _commit_buckets(shade_buckets, materials, 256, false)
		bulbs = MeshInstance3D.new()
		bulbs.name = "Bulbs"
		bulbs.mesh = bulbs_mesh
		bulbs.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		bulbs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(bulbs)
		bulbs.owner = root

	return {"salon": salon, "bulbs": bulbs, "table_book_poses": table_book_poses}


static func _tile_rect(slot: int, grid: int) -> Rect2:
	var col := slot % grid
	var row := slot / grid
	var step := 1.0 / float(grid)
	var pad := step * 0.02
	return Rect2(col * step + pad, row * step + pad, step - 2.0 * pad, step - 2.0 * pad)


static func _extract_tables(mesh: ArrayMesh) -> Dictionary:
	var result: Dictionary = {}
	for kind: String in TABLE_ORIGINS:
		result[kind] = {}
	for s in mesh.get_surface_count():
		var key := mesh.surface_get_material(s).resource_name
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var uv2s: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2] if arrays[Mesh.ARRAY_TEX_UV2] != null else PackedVector2Array()
		var tans: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT] if arrays[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]

		# Keep exact 24-vertex layout for tabletop book page blocks so bindery.gd wraps them cleanly.
		if key in BOOK_KEYS:
			for start in range(0, verts.size(), 24):
				var center := (verts[start] + verts[start + 21]) * 0.5
				var kind := _nearest_table(center)
				var origin: Vector3 = TABLE_ORIGINS[kind]
				var out_v := PackedVector3Array()
				var out_n := PackedVector3Array()
				var out_uv := PackedVector2Array()
				var out_uv2 := PackedVector2Array()
				var out_t := PackedFloat32Array()
				var out_i := PackedInt32Array()
				for k in range(start, start + 24):
					out_v.append(verts[k] - origin)
					out_n.append(norms[k])
					out_uv.append(uvs[k])
					out_uv2.append(uv2s[k] if k < uv2s.size() else Vector2.ZERO)
					if k * 4 + 3 < tans.size():
						out_t.append(tans[k * 4])
						out_t.append(tans[k * 4 + 1])
						out_t.append(tans[k * 4 + 2])
						out_t.append(tans[k * 4 + 3])
				for k in range(0, indices.size(), 3):
					var a := indices[k]
					if a >= start and a < start + 24:
						out_i.append(a - start)
						out_i.append(indices[k + 1] - start)
						out_i.append(indices[k + 2] - start)
				result[kind][key] = {
					"verts": out_v, "norms": out_n, "uvs": out_uv,
					"uv2s": out_uv2, "tans": out_t, "idx": out_i,
					"book_center": center - origin,
				}
			continue

		# General surface: assign every triangle to its nearest table center.
		var per_kind: Dictionary = {}
		for kind: String in TABLE_ORIGINS:
			per_kind[kind] = PackedInt32Array()
		for k in range(0, indices.size(), 3):
			var c := (verts[indices[k]] + verts[indices[k + 1]] + verts[indices[k + 2]]) / 3.0
			var kind := _nearest_table(c)
			var tri_list: PackedInt32Array = per_kind[kind]
			tri_list.append(indices[k])
			tri_list.append(indices[k + 1])
			tri_list.append(indices[k + 2])
		for kind: String in TABLE_ORIGINS:
			var tris: PackedInt32Array = per_kind[kind]
			if tris.is_empty():
				continue
			var origin: Vector3 = TABLE_ORIGINS[kind]
			result[kind][key] = _compact_part(verts, norms, uvs, uv2s, tans, tris, origin)
	return result


static func _extract_near(mesh: ArrayMesh, origin: Vector3, radius: float, max_y: float) -> Dictionary:
	var parts: Dictionary = {}
	for s in mesh.get_surface_count():
		var key := mesh.surface_get_material(s).resource_name
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var uv2s: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2] if arrays[Mesh.ARRAY_TEX_UV2] != null else PackedVector2Array()
		var tans: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT] if arrays[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var tris := PackedInt32Array()
		for k in range(0, indices.size(), 3):
			var c := (verts[indices[k]] + verts[indices[k + 1]] + verts[indices[k + 2]]) / 3.0
			if c.y <= max_y and Vector2(c.x - origin.x, c.z - origin.z).length() <= radius:
				tris.append(indices[k])
				tris.append(indices[k + 1])
				tris.append(indices[k + 2])
		if not tris.is_empty():
			parts[key] = _compact_part(verts, norms, uvs, uv2s, tans, tris, origin)
	return parts


static func _nearest_table(point: Vector3) -> String:
	var best := "coffee_large"
	var best_d := INF
	for kind: String in TABLE_ORIGINS:
		var o: Vector3 = TABLE_ORIGINS[kind]
		var d := Vector2(point.x - o.x, point.z - o.z).length_squared()
		if d < best_d:
			best_d = d
			best = kind
	return best


static func _compact_part(
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	uvs: PackedVector2Array,
	uv2s: PackedVector2Array,
	tans: PackedFloat32Array,
	tris: PackedInt32Array,
	origin: Vector3
) -> Dictionary:
	var remap: Dictionary[int, int] = {}
	var out_v := PackedVector3Array()
	var out_n := PackedVector3Array()
	var out_uv := PackedVector2Array()
	var out_uv2 := PackedVector2Array()
	var out_t := PackedFloat32Array()
	var out_i := PackedInt32Array()
	for old_idx: int in tris:
		if old_idx not in remap:
			remap[old_idx] = out_v.size()
			out_v.append(verts[old_idx] - origin)
			out_n.append(norms[old_idx])
			out_uv.append(uvs[old_idx] if old_idx < uvs.size() else Vector2.ZERO)
			out_uv2.append(uv2s[old_idx] if old_idx < uv2s.size() else Vector2.ZERO)
			if old_idx * 4 + 3 < tans.size():
				out_t.append(tans[old_idx * 4])
				out_t.append(tans[old_idx * 4 + 1])
				out_t.append(tans[old_idx * 4 + 2])
				out_t.append(tans[old_idx * 4 + 3])
		out_i.append(remap[old_idx])
	return {"verts": out_v, "norms": out_n, "uvs": out_uv, "uv2s": out_uv2, "tans": out_t, "idx": out_i}


static func _append_transformed(
	buckets: Dictionary[String, Dictionary],
	key: String,
	part: Dictionary,
	pose: Transform3D,
	tile_uv: Rect2
) -> void:
	if key not in buckets:
		buckets[key] = {
			"verts": PackedVector3Array(),
			"norms": PackedVector3Array(),
			"uvs": PackedVector2Array(),
			"uv2s": PackedVector2Array(),
			"tans": PackedFloat32Array(),
			"idx": PackedInt32Array(),
		}
	var dst := buckets[key]
	var dst_v: PackedVector3Array = dst["verts"]
	var dst_n: PackedVector3Array = dst["norms"]
	var dst_uv: PackedVector2Array = dst["uvs"]
	var dst_uv2: PackedVector2Array = dst["uv2s"]
	var dst_t: PackedFloat32Array = dst["tans"]
	var dst_i: PackedInt32Array = dst["idx"]

	var src_v: PackedVector3Array = part["verts"]
	var src_n: PackedVector3Array = part["norms"]
	var src_uv: PackedVector2Array = part["uvs"]
	var src_uv2: PackedVector2Array = part["uv2s"]
	var src_t: PackedFloat32Array = part["tans"]
	var src_i: PackedInt32Array = part["idx"]

	var base := dst_v.size()
	var basis := pose.basis
	for i in src_v.size():
		dst_v.append(pose * src_v[i])
		dst_n.append((basis * src_n[i]).normalized())
		dst_uv.append(src_uv[i])
		var u2 := src_uv2[i] if i < src_uv2.size() else Vector2.ZERO
		dst_uv2.append(tile_uv.position + u2 * tile_uv.size)
		if i * 4 + 3 < src_t.size():
			var t := (basis * Vector3(src_t[i * 4], src_t[i * 4 + 1], src_t[i * 4 + 2])).normalized()
			dst_t.append(t.x)
			dst_t.append(t.y)
			dst_t.append(t.z)
			dst_t.append(src_t[i * 4 + 3])
	for idx_val: int in src_i:
		dst_i.append(base + idx_val)


static func _commit_buckets(
	buckets: Dictionary[String, Dictionary],
	materials: Dictionary[String, Material],
	lightmap_size: int,
	include_uv2: bool
) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.lightmap_size_hint = Vector2i.ONE * lightmap_size
	for key: String in buckets:
		var b := buckets[key]
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		var b_verts: PackedVector3Array = b["verts"]
		var b_uv2s: PackedVector2Array = b["uv2s"]
		var b_tans: PackedFloat32Array = b["tans"]
		arrays[Mesh.ARRAY_VERTEX] = b_verts
		arrays[Mesh.ARRAY_NORMAL] = b["norms"]
		arrays[Mesh.ARRAY_TEX_UV] = b["uvs"]
		if include_uv2 and b_uv2s.size() == b_verts.size():
			arrays[Mesh.ARRAY_TEX_UV2] = b_uv2s
		if b_tans.size() == b_verts.size() * 4:
			arrays[Mesh.ARRAY_TANGENT] = b_tans
		arrays[Mesh.ARRAY_INDEX] = b["idx"]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		if key in materials:
			mesh.surface_set_material(mesh.get_surface_count() - 1, materials[key])
	return mesh
