extends SceneTree

# 実行: godot --headless --path game --script res://tests/placement_editor_test.gd
# 配置エディタ (開発用) を確かめる: 始める・終わる、見ている先、置く、消す、向き、夜だけ、出る距離、保存、書き出したゲームでは作らない

var failures: Array[String] = []
var directory := ProjectSettings.globalize_path("user://placement_editor_test")


func check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures.append(label)


func _frames(count: int) -> void:
	for i in count:
		await physics_frame


func _action(name: String) -> InputEventAction:
	var event := InputEventAction.new()
	event.action = name
	event.pressed = true
	return event


# 配置の id から、置かれたノードを探す
func _placed(scene: Node, id: String) -> Node:
	for node in scene.find_children("*", "Node3D", true, false):
		if node.has_meta("placement_id") and node.get_meta("placement_id") == id and not node.is_queued_for_deletion():
			return node
	return null


# 平らな広い地面 (60 m 四方。西南の角が原点) の GLB を作る。敵と的が置ける広さが要る
func _write_flat_glb(path: String) -> void:
	var cells := 12  # 5 m の格子 (始める場所は、中央に近い頂点の上になる)
	var vertices := PackedVector3Array()
	for z in cells + 1:
		for x in cells + 1:
			vertices.append(Vector3(x * 5.0, 0.0, -60.0 + z * 5.0))  # 東西 0〜60、南北 -60〜0 (タイルの座標)
	var indices := PackedInt32Array()
	for z in cells:
		for x in cells:
			var i := z * (cells + 1) + x
			indices.append_array([i, i + 1, i + cells + 1, i + 1, i + cells + 2, i + cells + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = indices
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


func _write_json(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()


func _start(world_path: String, placements_dir: String, enabled := true) -> Node:
	var scene: Node = load("res://scenes/world_local.tscn").instantiate()
	var settings := GameSettings.new()
	settings.weather_enabled = false
	settings.time_mode = "fixed"
	settings.fixed_hour = 12.0
	scene.get_node("DayNight").settings = settings
	var world_node := scene.get_node("World")
	world_node.world_path = world_path
	world_node.save_enabled = false
	world_node.placements_directory = placements_dir
	world_node.editor_enabled = enabled
	root.add_child(scene)
	return scene


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(directory)
	var flat_path := directory + "/flat.glb"
	_write_flat_glb(flat_path)
	_write_json(directory + "/flat.json", {"origin": [1000.0, 2000.0, 0.0], "size": [60.0, 1.0, 60.0], "world_id": "editor-flat", "name": "平らな地面"})
	var placements_dir := directory + "/placements"
	DirAccess.make_dir_recursive_absolute(placements_dir)
	_write_json(placements_dir + "/editor-flat.json", {"version": 1, "world_id": "editor-flat", "items": [
		{"id": "skeleton-1", "type": "skeleton", "east": 1010.0, "north": 2010.0, "trigger_radius": 20.0},
		{"id": "night-1", "type": "skeleton", "east": 1010.0, "north": 2050.0, "night_only": true, "trigger_radius": 5.0},
	]})

	# 書き出したゲームでは、エディタを作らない
	var release := _start(flat_path, placements_dir, false)
	await _frames(10)
	check(release.get_node("World").editor == null, "書き出したゲーム (editor_enabled = false) では、エディタを作らない")
	release.queue_free()
	await process_frame

	var scene := _start(flat_path, placements_dir)
	await _frames(60)
	var world: Node = scene.get_node("World")
	var player: CharacterBody3D = scene.get_node("Player")
	var editor: PlacementEditor = world.editor
	check(editor != null and not editor.active and not player.edit_mode and not world.editing, "デバッグビルドでは、エディタがあり、始めは、編集していない")
	check(_placed(scene, "skeleton-1") == null and _placed(scene, "night-1") == null, "(準備) 編集の前は、出る条件のとおり: 遠い敵 (近づくと現れる) と、夜だけの敵 (昼) は、いない")

	# 攻撃の途中で始めると、その攻撃と、続けて攻撃する予約は、中断される (止まった敵に、当たらない)
	var attacks := [0]
	player.combat.attacked.connect(func(_index: int) -> void: attacks[0] += 1)
	check(player.combat.try_attack() and player.combat.try_attack() and player.combat.is_busy(), "(準備) 攻撃を始め、続けて攻撃する予約も入れた")
	editor.set_active(true)
	check(not player.combat.is_busy(), "攻撃の途中で編集を始めると、その攻撃は、中断される")
	await create_timer(1.2).timeout
	check(attacks[0] == 1 and not player.combat.is_busy(), "続けて攻撃する予約も、中断される (攻撃は、始めの 1 回だけ)")
	editor.set_active(false)
	await create_timer(0.3).timeout

	# 始める: 出る条件に関係なく、全部出る。止まる。主人公は、戦わない
	editor.set_active(true)
	var far := _placed(scene, "skeleton-1")
	var night := _placed(scene, "night-1")
	check(editor.active and player.edit_mode and world.editing, "F2 で、編集が始まる")
	check(far != null and night != null, "編集中は、出る条件に関係なく、全ての項目が出る")
	check(far.process_mode == Node.PROCESS_MODE_DISABLED and night.process_mode == Node.PROCESS_MODE_DISABLED, "編集中は、置いたものが止まる (動かない、攻撃しない)")
	player._unhandled_input(_action("attack"))
	check(not player.combat.is_busy(), "編集中は、攻撃の操作をしても、攻撃しない")
	await create_timer(0.6).timeout
	check(_placed(scene, "night-1") != null, "編集中は、出る条件による、片付けが止まる (夜だけの敵が、昼でも、消えない)")

	# 見ている先: 上から下へ、地面に当たる。プレイヤーには、当たらない
	var hit: Variant = editor.raycast(Vector3(45.0, 20.0, -15.0), Vector3.DOWN)
	check(hit != null and absf((hit as Vector3).y) < 0.01 and absf((hit as Vector3).x - 45.0) < 0.01, "上から下へ探すと、地面に当たる: %s" % [hit])
	check(editor.raycast(Vector3(500.0, 20.0, 500.0), Vector3.DOWN) == null, "地面のない所は、null")

	# 置く
	check(editor.types() == ["dummy", "skeleton", "skeleton_mage", "skeleton_null"] and editor.selected_type() == "dummy", "種類は、名前の順。始めは、先頭")
	editor.cycle_type()
	check(editor.selected_type() == "skeleton", "Tab で、次の種類")
	editor.cycle_type(-1)
	editor.cycle_type(-1)
	check(editor.selected_type() == "skeleton_null", "Shift + Tab で、前の種類 (先頭から戻ると、最後)")
	editor.cycle_type()
	editor.cycle_type()  # dummy → skeleton
	var tile: Dictionary = world.tile_at(Vector3(45.0, 0.0, -15.0))
	editor.pending_yaw = 90.0
	var spot := Vector3(45.0, 0.0, -15.0)  # 東 45 m、北 15 m (篝火は、中央の東 30 m、北 30 m にある)
	var item := editor.place_at(spot)
	check(not item.is_empty() and item.id == "skeleton-2" and item.type == "skeleton", "見ている所へ置く。id は、使っていない番号 (skeleton-2): %s" % [item.get("id")])
	check(is_equal_approx(item.east, 1045.0) and is_equal_approx(item.north, 2015.0) and is_equal_approx(item.yaw_deg, 90.0), "場所は、測量座標の東・北 (1045、2015)。向きは、次に置くものの向き")
	var node := _placed(scene, "skeleton-2")
	check(node is Enemy and absf(node.global_position.x - 45.0) < 0.01 and absf(node.global_position.z + 15.0) < 0.01, "置いたものが、その場所に出る")
	check(is_equal_approx(node.get_node("Model").rotation.y, -deg_to_rad(90.0)), "向き: 東 (90°) を向く (北を 0 とする。真上から見て、時計回り)")
	check(node.process_mode == Node.PROCESS_MODE_DISABLED, "置いたものも、編集中は止まっている")
	check(tile.items.size() == 3 and editor.dirty.has("editor-flat"), "項目に加わり、未保存になる")

	# 置けない所
	check(editor.place_at(Vector3(45.4, 0.0, -15.2)).is_empty() and editor.status.contains("近すぎ"), "ほかのものに近すぎる所には、置かない: %s" % editor.status)
	# 置いてある敵が、動いたあとでも、保存する座標 (初期位置) に近い所には、置けない
	var moved_from: Vector3 = far.global_position
	far.global_position += Vector3(8.0, 0.0, 0.0)  # 追って、動いた、として
	var saved_spot := Vector3(10.0, 0.0, -10.0)  # skeleton-1 の、保存する座標 (東 1010、北 2010)
	check(editor.place_at(saved_spot + Vector3(0.3, 0.0, 0.0)).is_empty() and editor.status.contains("近すぎ"), "敵が動いたあとでも、保存する座標に近い所には、置かない: %s" % editor.status)
	far.global_position = moved_from
	check(editor.place_at(Vector3(900.0, 0.0, 900.0)).is_empty() and editor.status.contains("置けません"), "世界の外には、置かない: %s" % editor.status)
	var fire: Node3D = world.find_child("StartBonfire", true, false)
	var in_shelter := fire.global_position + Vector3(2.0, 0.0, 0.0)
	var count_before: int = tile.items.size()
	check(editor.place_at(in_shelter).is_empty() and editor.status.contains("守り") and tile.items.size() == count_before, "篝火の守りの中には、敵を置かない: %s" % editor.status)
	editor.type_index = 0  # dummy
	check(not editor.place_at(in_shelter).is_empty(), "的は、守りの中にも置ける (敵ではない)")
	editor.type_index = 1

	# 見ているもの
	var found := editor.pick_item(Vector3(45.5, 0.0, -15.5))
	check(not found.is_empty() and found.item.id == "skeleton-2", "見ている所の近くのものを、見つける")
	check(editor.pick_item(Vector3(20.0, 0.0, -50.0)).is_empty(), "近くに何もなければ、空")

	# 向き、夜だけ、出る距離
	editor.rotate_by(found, 30.0)
	check(is_equal_approx(found.item.yaw_deg, 120.0) and is_equal_approx(_placed(scene, "skeleton-2").get_node("Model").rotation.y, -deg_to_rad(120.0)), "Z / C で、見ているものの向きが変わり、見た目も向く (120°)")
	editor.rotate_by(found, 300.0)
	check(is_equal_approx(found.item.yaw_deg, 60.0), "向きは、360° で、一周する")
	editor.rotate_by({}, 15.0)
	check(is_equal_approx(editor.pending_yaw, 105.0), "何も見ていなければ、次に置くものの向きを回す")
	editor.toggle_night(found)
	check(found.item.night_only, "N で、夜だけにする")
	editor.toggle_night(found)
	check(not found.item.night_only, "もう一度で、戻る")
	editor.change_radius(found, 5.0)
	editor.change_radius(found, 5.0)
	check(is_equal_approx(found.item.trigger_radius, 10.0), "] で、出る距離が増える (10 m)")
	editor.change_radius(found, -50.0)
	check(is_equal_approx(found.item.trigger_radius, 0.0), "[ で減らしても、0 (いつもいる) より下にならない")
	editor.change_radius(found, 500.0)
	check(is_equal_approx(found.item.trigger_radius, PlacementEditor.MAX_RADIUS), "上限がある")
	editor.change_radius(found, -PlacementEditor.MAX_RADIUS)

	# 湧き直しの秒数
	editor.change_respawn(found, 30.0)
	editor.change_respawn(found, 30.0)
	check(is_equal_approx(found.item.respawn_seconds, 60.0), "= で、湧き直しの秒数が増える (60 秒)")
	editor.change_respawn(found, -500.0)
	check(is_equal_approx(found.item.respawn_seconds, 0.0), "- で減らしても、0 (休むか、復活した時だけ) より下にならない")
	editor.change_respawn(found, 9999.0)
	check(is_equal_approx(found.item.respawn_seconds, PlacementEditor.MAX_RESPAWN), "上限がある")
	editor.change_respawn(found, -PlacementEditor.MAX_RESPAWN + 90.0)
	editor.change_respawn({}, 30.0)
	check(editor.status.contains("ありません") and is_equal_approx(found.item.respawn_seconds, 90.0), "何も見ていなければ、変えない")

	# 消す
	editor.delete_item(found)
	check(_placed(scene, "skeleton-2") == null and not tile.items.any(func(i: Dictionary) -> bool: return i.id == "skeleton-2"), "右クリックで、見ているものが、消える (項目も、ノードも)")
	editor.delete_item({})
	check(editor.status.contains("ありません"), "何も見ていなければ、消さない")
	var again := editor.place_at(spot)
	check(again.id == "skeleton-2", "消した番号は、また使われる")

	# 保存
	var path := placements_dir + "/editor-flat.json"
	var before := FileAccess.get_file_as_string(path)
	# 書き込みに失敗した (途中までしか書けない) 時は、前のファイルを残し、未保存のままにする
	Placements.fail_writes = true
	var failed := editor.save()
	Placements.fail_writes = false
	check(failed != OK and editor.dirty.has("editor-flat") and FileAccess.get_file_as_string(path) == before and not FileAccess.file_exists(path + ".tmp"), "書き込みに失敗したら、前のファイルを残し、未保存のままにする (一時ファイルも残さない): %s" % editor.status)
	check(editor.save() == OK and editor.dirty.is_empty(), "F3 で、保存できる")
	var saved := Placements.load_for("editor-flat", placements_dir)
	var ids := saved.map(func(i: Dictionary) -> String: return i.id)
	check(ids == ["skeleton-1", "night-1", "dummy-1", "skeleton-2"], "保存したファイルを、読み込み直すと、同じ項目が並ぶ: %s" % [ids])
	var reloaded := {}
	for entry in saved:
		reloaded[entry.id] = entry
	check(reloaded["skeleton-1"].trigger_radius == 20.0 and reloaded["night-1"].night_only and is_equal_approx(reloaded["skeleton-2"].yaw_deg, 105.0), "出る距離、夜だけ、向きも、保存される")
	check(FileAccess.get_file_as_string(path) != before and not FileAccess.file_exists(path + ".tmp"), "ファイルが書き換わり、一時ファイルは残らない")

	# 終わる: 動けるようになる。出る条件に戻る (夜だけの敵は、昼なので、片付く)
	editor.set_active(false)
	await create_timer(0.6).timeout
	check(not editor.active and not player.edit_mode and not world.editing, "F2 で、編集が終わる")
	check(_placed(scene, "night-1") == null, "終わると、出る条件に戻る (昼の、夜だけの敵は、片付く)")
	var kept := _placed(scene, "skeleton-2")
	check(kept != null and kept.process_mode != Node.PROCESS_MODE_DISABLED, "終わると、置いたものは、動けるようになる")
	player._unhandled_input(_action("attack"))
	check(player.combat.is_busy(), "終わると、また、攻撃できる")

	# 編集で置いた敵を、編集を終えてから倒すと、休むまで、現れ直さない (倒した記録が付く)
	kept.take_damage(1000.0, player)
	await create_timer(2.4).timeout
	world._update_placements()
	await _frames(3)
	check(_placed(scene, "skeleton-2") == null and tile.defeated.has("skeleton-2"), "編集で置いた敵も、倒すと記録され、休むまで、現れ直さない")

	# 編集を始めると、飛んでいる魔法の弾は、消える。編集中は、ダメージを受けない
	player.global_position = Vector3(45.0, 1.0, -45.0)  # 篝火の守りの外 (守りの中では、弾は、すぐ消える)
	player.velocity = Vector3.ZERO
	await _frames(10)
	var bolt := MagicBolt.launch(world, player.global_position + Vector3(8.0, 1.0, 0.0), player.global_position + Vector3(0.0, 1.0, 0.0), null)
	await process_frame
	check(bolt != null and is_instance_valid(bolt) and not bolt.is_queued_for_deletion(), "(準備) 魔法の弾が、飛んでいる (守りの外)")
	editor.set_active(true)
	await process_frame
	check(get_nodes_in_group("enemy_projectile").filter(func(b: Node) -> bool: return is_instance_valid(b) and not b.is_queued_for_deletion()).is_empty(), "編集を始めると、飛んでいる魔法の弾は、消える")
	var health_before: float = player.combat.health
	check(not player.take_damage(30.0) and is_equal_approx(player.combat.health, health_before), "編集中は、プレイヤーは、ダメージを受けない")
	editor.set_active(false)
	check(player.take_damage(1.0), "編集を終えると、またダメージを受ける")
	player.combat.revive()

	# 編集中に、タイルが読み込み終わった時 (_place_objects) も、全部出して、止める
	editor.set_active(true)
	for each in tile.items:
		world.edit_remove(tile, each.id)
	world._place_objects(tile)
	var all_shown: bool = tile.items.all(func(i: Dictionary) -> bool: return is_instance_valid(tile.placed.get(i.id)))
	var all_frozen: bool = tile.placed.values().all(func(n: Node) -> bool: return n.process_mode == Node.PROCESS_MODE_DISABLED)
	check(all_shown and all_frozen and tile.placed.size() == tile.items.size(), "編集中に読み込み終わったタイルも、全ての項目が出て、止まる (%d / %d)" % [tile.placed.size(), tile.items.size()])
	editor.set_active(false)

	scene.queue_free()
	await process_frame
	quit(1 if failures.size() > 0 else 0)
