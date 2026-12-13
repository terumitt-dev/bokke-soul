extends SceneTree

# 実行: godot --headless --path game --script res://tests/forest_test.gd
# 森 (地形の隣の <タイル>.trees.json) を確かめる: 読み込み (使えない行は飛ばす)、木の位置 (東は +x、北は -z、標高は origin から)、
# 種類ごとのまとめ、点の表現 (PointWorld) での、素材と、見え方

var failures: Array[String] = []
var directory := ProjectSettings.globalize_path("user://forest_test")


func check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures.append(label)


func _write(name: String, text: String) -> void:
	var file := FileAccess.open("%s/%s" % [directory, name], FileAccess.WRITE)
	file.store_string(text)
	file.close()


# 東西 0〜40 m、南北 -30〜0 の平らな板の GLB
func _write_glb(path: String) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(0, 0, -30), Vector3(40, 0, -30), Vector3(40, 0, 0), Vector3(0, 0, 0)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 3, 1, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var root_node := Node3D.new()
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	root_node.add_child(instance)
	var state := GLTFState.new()
	var document := GLTFDocument.new()
	document.append_from_scene(root_node, state)
	document.write_to_filesystem(state, path)
	root_node.free()


func _trees_json(rows: Array, version := 1) -> String:
	return JSON.stringify({"version": version, "fields": ["east", "north", "ground_z", "height", "radius", "kind"], "trees": rows})


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(directory)

	# 読み込み: ふつうの行 / 使えない行 (数でない、足りない、種類が不明、高さ 0 以下) は飛ばす
	var good_path := directory + "/good.glb"
	_write("good.trees.json", _trees_json([
		[10.0, 5.0, 1012.5, 12.0, 3.0, 0],
		[20, 10, 1013, 8, 2, 1],
		[1.0, 2.0, 3.0, 4.0, 5.0],
		["1", 2.0, 3.0, 4.0, 5.0, 0],
		[1.0, 2.0, 3.0, 4.0, 5.0, 2],
		[1.0, 2.0, 3.0, 0.0, 5.0, 0],
		[1.0, 2.0, 3.0, 4.0, -1.0, 0],
		"文字列",
	]))
	var rows := Forest.load_trees(good_path)
	check(rows.size() == 2, "使える行だけ読む (形が違う、種類が不明、高さや半径が 0 以下は飛ばす): %d 本" % rows.size())
	check(Forest.load_trees(directory + "/none.glb").is_empty(), "ファイルがなければ、空 (木のない世界で動く)")
	_write("broken.trees.json", "{ これは JSON ではありません")
	_write("old.trees.json", _trees_json([[1.0, 2.0, 3.0, 4.0, 5.0, 0]], 99))
	_write("array.trees.json", "[1]")
	check(Forest.load_trees(directory + "/broken.glb").is_empty() and Forest.load_trees(directory + "/array.glb").is_empty(), "壊れたファイル、形が違うファイルは、空")
	check(Forest.load_trees(directory + "/old.glb").is_empty(), "知らない版のファイルは、空")

	# 木の位置: 東は +x、北は -z (origin からの距離)。標高は、地形の origin の標高を引いたもの。根元は、少し沈める
	var transform := Forest.tree_transform([10.0, 5.0, 1012.5, 12.0, 3.0, 0], 1000.0, 0)
	check(is_equal_approx(transform.origin.x, 10.0) and is_equal_approx(transform.origin.z, -5.0), "木の位置: 東 10 m は x = +10、北 5 m は z = -5: %s" % [transform.origin])
	check(is_equal_approx(transform.origin.y, 12.5 - Forest.SINK), "木の高さの基準: 標高 1012.5 - origin の 1000 = 12.5。根元は %.1f m 沈める" % Forest.SINK)
	check(transform.basis.get_scale().is_equal_approx(Vector3(3.0, 12.0, 3.0)), "大きさ: 半径 3、高さ 12: %s" % [transform.basis.get_scale()])
	var other := Forest.tree_transform([10.0, 5.0, 1012.5, 12.0, 3.0, 0], 1000.0, 1)
	check(not transform.basis.x.is_equal_approx(other.basis.x), "隣り合う木は、向きが違う (同じ向きに並ばない)")

	# 形: 落葉樹も、針葉樹も、三角形がある。落葉樹は、幹と枝 (細い)、針葉樹は、円錐 (広い)
	var deciduous := Forest.deciduous_mesh()
	var conifer := Forest.conifer_mesh()
	check(deciduous.get_surface_count() == 1 and conifer.get_surface_count() == 1, "それぞれ、1 つの面にまとまる")
	var deciduous_box := deciduous.get_aabb()
	var conifer_box := conifer.get_aabb()
	check(deciduous_box.size.y > 0.9 and deciduous_box.size.y < 1.1 and conifer_box.size.y > 0.95 and conifer_box.size.y < 1.05, "高さ 1 の木になっている (落葉樹 %.2f、針葉樹 %.2f)" % [deciduous_box.size.y, conifer_box.size.y])
	check(conifer_box.size.x > 0.9 and conifer_box.size.x < 1.2 and deciduous_box.size.x > 0.5, "広がり: 針葉樹は、半径 0.55 (幅 1.1)、落葉樹は、枝が広がる (幅 %.2f)" % deciduous_box.size.x)
	check(deciduous_box.position.y > -0.01 and conifer_box.position.y > -0.01, "根元は、y = 0 (地面)")

	# 世界に付く: 木のある世界は、メタデータが付く (origin が要る)。ない世界は、付かない
	_write_glb(good_path)
	_write("good.json", JSON.stringify({"origin": [1000.0, 2000.0, 1000.0], "size": [40.0, 5.0, 30.0], "world_id": "forest-good", "name": "木のある地面"}))
	var loaded: Dictionary = WorldLoader.load_world(good_path)
	check(loaded.node.has_meta(WorldLoader.FOREST_META) and loaded.node.get_meta(WorldLoader.FOREST_META).trees.size() == 2 and is_equal_approx(loaded.node.get_meta(WorldLoader.FOREST_META).origin_z, 1000.0), "木のある世界は、読み込むと、森が付く (origin の標高も)")
	var no_origin := directory + "/noorigin.glb"
	_write_glb(no_origin)
	_write("noorigin.trees.json", _trees_json([[1.0, 2.0, 3.0, 4.0, 5.0, 0]]))
	check(not WorldLoader.load_world(no_origin).node.has_meta(WorldLoader.FOREST_META), ".json (origin) がなければ、木を付けない (標高の基準が分からない)")
	var bare := directory + "/bare.glb"
	_write_glb(bare)
	check(not WorldLoader.load_world(bare).node.has_meta(WorldLoader.FOREST_META), "木の一覧がない世界には、付かない")

	# 点の表現: 木が立つ。種類ごとにまとまる。地面と同じ仕組みの素材。表し方 (面あり / 点だけ) で、見え方が変わる
	var player := Node3D.new()
	root.add_child(player)
	var world: Node3D = loaded.node
	root.add_child(world)
	var points := PointWorld.new()
	root.add_child(points)
	await process_frame
	points.setup(world, player)
	var groups := world.find_children("Trees_*", "MultiMeshInstance3D", true, false)
	var counts := {}
	for group: MultiMeshInstance3D in groups:
		counts[group.name] = group.multimesh.instance_count
	check(counts == {"Trees_deciduous": 1, "Trees_conifer": 1}, "種類ごとの MultiMesh に、まとめて立つ: %s" % [counts])
	var material: Material = (groups[0] as MultiMeshInstance3D).material_override
	check(material is ShaderMaterial and (material as ShaderMaterial).get_shader_parameter("reveal_tex") == points.reveal.texture, "木の素材は、地面と同じ仕組み (確かめた所ほど明るい) で、同じ地図を使う")
	check(points._tree_materials.size() == 2 and groups.all(func(g: MultiMeshInstance3D) -> bool: return g.visible), "面と点のどちらも見せる時は、木も見える")
	points.set_mode(PointWorld.Mode.POINTS_ONLY)
	check(groups.all(func(g: MultiMeshInstance3D) -> bool: return not g.visible), "点だけの時は、木は隠れる")
	points.set_mode(PointWorld.Mode.MESH_AND_POINTS)
	check(groups.all(func(g: MultiMeshInstance3D) -> bool: return g.visible), "戻すと、また見える")

	# 木のない世界は、何も立たない (今までどおり)
	var bare_world: Node3D = WorldLoader.load_world(bare).node
	root.add_child(bare_world)
	var bare_points := PointWorld.new()
	root.add_child(bare_points)
	await process_frame
	bare_points.setup(bare_world, player)
	check(bare_world.find_children("Trees_*", "MultiMeshInstance3D", true, false).is_empty() and bare_points._tree_materials.is_empty(), "木のない世界には、何も立たない")

	quit(1 if failures.size() > 0 else 0)
