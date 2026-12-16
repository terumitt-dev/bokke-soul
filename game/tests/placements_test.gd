extends SceneTree

# 実行: godot --headless --path game --script res://tests/placements_test.gd
# 配置の仕組みを確かめる: データの読み込み (使えないものは飛ばす)、測量座標 → ゲームの座標、地面の高さ、置いたノード、リポジトリの配置データ、
# 出る条件 (近さ trigger_radius、夜だけ night_only)、篝火の守り

var failures: Array[String] = []
var directory := ProjectSettings.globalize_path("user://placements_test")


func check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures.append(label)


func _write(name: String, text: String) -> void:
	var file := FileAccess.open("%s/%s" % [directory, name], FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _doc(items: Array, world_id := "w1", version := 1) -> String:
	return JSON.stringify({"version": version, "world_id": world_id, "items": items})


# 東西 0〜40 m、南北 -30〜0 の板。高さは、東へ 0.1 m/m で上る
func _slope(extra_height := 0.0) -> MeshInstance3D:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(0, extra_height, -30), Vector3(40, 4.0 + extra_height, -30), Vector3(40, 4.0 + extra_height, 0), Vector3(0, extra_height, 0)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 3, 1, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	return instance


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(directory)

	# 読み込み: ふつうのデータ
	_write("w1.json", _doc([
		{"id": "a-1", "type": "skeleton", "east": 1020.0, "north": 2010.0},
		{"id": "b_2", "type": "dummy", "east": 1005, "north": 2005},
	]))
	var items := Placements.load_for("w1", directory)
	check(items.size() == 2 and items[0].id == "a-1" and items[0].type == "skeleton" and items[1].east == 1005.0, "ふつうのデータを読める (整数も、数として読む)")

	# 使えない項目は、飛ばす (ほかの項目は、置く)
	_write("w2.json", _doc([
		{"id": "ok", "type": "dummy", "east": 1.0, "north": 2.0},
		{"id": "ok", "type": "dummy", "east": 3.0, "north": 4.0},
		{"id": "bad type", "type": "dummy", "east": 1.0, "north": 2.0},
		{"id": "../x", "type": "dummy", "east": 1.0, "north": 2.0},
		{"id": "unknown", "type": "dragon", "east": 1.0, "north": 2.0},
		{"id": "nonnum", "type": "dummy", "east": "1", "north": 2.0},
		{"id": "nonorth", "type": "dummy", "east": 1.0},
		"文字列",
		{"id": "last", "type": "skeleton", "east": 5.0, "north": 6.0},
	], "w2"))
	var mixed := Placements.load_for("w2", directory)
	check(mixed.map(func(i: Dictionary) -> String: return i.id) == ["ok", "last"], "使えない項目 (id の重複・不正、不明な種類、数でない場所、形が違う) は飛ばし、ほかは置く: %s" % [mixed.map(func(i: Dictionary) -> String: return i.id)])

	# ファイルが使えない時は、空
	_write("broken.json", "{ これは JSON ではありません")
	_write("old.json", _doc([{"id": "x", "type": "dummy", "east": 1.0, "north": 2.0}], "old", 99))
	_write("other.json", _doc([{"id": "x", "type": "dummy", "east": 1.0, "north": 2.0}], "different"))
	_write("noitems.json", JSON.stringify({"version": 1, "world_id": "noitems"}))
	_write("array.json", "[1, 2]")
	check(Placements.load_for("nothing", directory).is_empty(), "ファイルがなければ、空 (何も置かずに動く)")
	check(Placements.load_for("broken", directory).is_empty() and Placements.load_for("array", directory).is_empty(), "壊れたファイル、形が違うファイルは、空")
	check(Placements.load_for("old", directory).is_empty(), "知らない版のファイルは、空 (読み違えて置かない)")
	check(Placements.load_for("other", directory).is_empty(), "ファイルの world_id が、世界と違えば、空 (名前をつけ違えても、別の世界に置かない)")
	check(Placements.load_for("noitems", directory).is_empty() and Placements.load_for("", directory).is_empty(), "items がない、世界の名前が空なら、空")

	# 測量座標 → タイルの座標: 東は +x、北は -z
	var origin := Vector3(1000.0, 2000.0, 50.0)
	var local := Placements.local_xz({"east": 1020.0, "north": 2010.0}, origin)
	check(is_equal_approx(local.x, 20.0) and is_equal_approx(local.y, -10.0), "東へ 20 m は x = +20、北へ 10 m は z = -10: %s" % [local])

	# 置く: 地面の高さに (斜面の上。持ち上げる量は、種類ごと)。タイルの位置 (offset) を足す。地面がなければ、飛ばす
	var parent := Node3D.new()
	root.add_child(parent)
	var ground := _slope()
	parent.add_child(ground)
	ground.position = Vector3(100.0, 0.0, -200.0)  # タイルの位置
	await process_frame
	var placed := Placements.place(Placements.load_for("w1", directory), origin, Vector3(100.0, 0.0, -200.0), [ground], parent)
	check(placed.size() == 2 and placed.has("a-1") and placed.has("b_2"), "置いたノードを、id で返す")
	var skeleton: Node3D = placed["a-1"]
	var expected_x := 100.0 + 20.0
	var expected_z := -200.0 - 10.0
	check(skeleton is Enemy and skeleton.name == "a-1" and skeleton.get_meta("placement_id") == "a-1", "種類のノードが、id の名前で置かれる")
	# 斜面: x = 20 で、高さは 2.0 (0.1 m/m)。骸骨は、0.05 持ち上げる
	check(is_equal_approx(skeleton.global_position.x, expected_x) and is_equal_approx(skeleton.global_position.z, expected_z), "場所は、タイルの座標に、タイルの位置を足したもの: %s" % [skeleton.global_position])
	check(absf(skeleton.global_position.y - 2.05) < 0.01, "高さは、地面の高さ (斜面の途中の 2.0) + 持ち上げ 0.05: %.3f" % skeleton.global_position.y)
	var placed_enemy := skeleton as Enemy
	check(placed_enemy.spawn_position.is_equal_approx(placed_enemy.global_position), "骸骨の戻る場所 (spawn_position) は、置いた場所 (原点ではない): %s" % [placed_enemy.spawn_position])
	var placed_at := placed_enemy.global_position
	placed_enemy.global_position = placed_at + Vector3(5.0, 0.0, 5.0)  # 追いかけて、動いた
	placed_enemy.reset()  # 休む・復活の時の、立て直し
	check(placed_enemy.global_position.is_equal_approx(placed_at), "立て直すと、置いた場所に戻る (原点へ飛ばない): %s" % [skeleton.global_position])
	check(placed["b_2"] is TrainingDummy and absf((placed["b_2"] as Node3D).global_position.y - 0.5) < 0.01, "的は、持ち上げず、地面の高さに置く (x = 5 の高さ 0.5)")
	check(Placements.TYPES.skeleton.get("respawn", false) and not Placements.TYPES.dummy.get("respawn", false), "骸骨は、倒しても現れ直す。的は、自分で起き上がる")

	var outside := Placements.place([{"id": "far", "type": "dummy", "east": 1500.0, "north": 2000.0, "ignored": true}], origin, Vector3.ZERO, [_slope()], parent)
	check(outside.is_empty(), "地面のない所 (タイルの外) の項目は、置かない")

	# 地面が重なる所は、いちばん上に置く
	var lower := _slope()
	var upper := _slope(5.0)
	parent.add_child(lower)
	parent.add_child(upper)
	await process_frame
	var layered := Placements.place([{"id": "top", "type": "dummy", "east": 1020.0, "north": 2010.0}], origin, Vector3.ZERO, [lower, upper], parent)
	check(layered.has("top") and absf((layered["top"] as Node3D).global_position.y - 7.0) < 0.01, "地面が重なる所は、いちばん上 (2.0 と 7.0 の、7.0) に置く")

	# 向き (yaw_deg): 省略は 0。360 で一周。数でなければ、その項目を飛ばす
	_write("yaw.json", _doc([
		{"id": "none", "type": "dummy", "east": 1.0, "north": 2.0},
		{"id": "wrap", "type": "dummy", "east": 1.0, "north": 2.0, "yaw_deg": 450},
		{"id": "neg", "type": "dummy", "east": 1.0, "north": 2.0, "yaw_deg": -90.0},
		{"id": "bad", "type": "dummy", "east": 1.0, "north": 2.0, "yaw_deg": "東"},
	], "yaw"))
	var yaws := Placements.load_for("yaw", directory)
	check(yaws.size() == 3 and yaws[0].yaw_deg == 0.0 and is_equal_approx(yaws[1].yaw_deg, 90.0) and is_equal_approx(yaws[2].yaw_deg, 270.0), "向き: 省略は 0、450° は 90°、-90° は 270°、数でなければ飛ばす")
	var faced := Node3D.new()
	Placements.apply_yaw(faced, 90.0)
	check(is_equal_approx(faced.rotation.y, -PI / 2.0), "向き: 東 (90°) は、Godot の回転で -90° (真上から見て時計回り)")
	var north_facing := Basis(Vector3.UP, faced.rotation.y) * Vector3(0.0, 0.0, -1.0)
	check(north_facing.is_equal_approx(Vector3(1.0, 0.0, 0.0)), "向き: 東を向くと、前が +x (東) になる")
	faced.free()

	# 測量座標 ↔ タイルの座標、id、保存 (読み直すと、同じ)
	var survey := Placements.survey_of(Placements.local_xz({"east": 1234.5, "north": 2345.25}, origin), origin)
	check(survey.is_equal_approx(Vector2(1234.5, 2345.25)), "survey_of は、local_xz の逆: %s" % [survey])
	check(Placements.next_id("dummy", [{"id": "dummy-1"}, {"id": "dummy-3"}] as Array[Dictionary]) == "dummy-2", "次の id は、使っていない、いちばん小さい番号")
	var original: Array[Dictionary] = [
		{"id": "a", "type": "skeleton", "east": 1.234, "north": -5.678, "yaw_deg": 45.0, "trigger_radius": 12.0, "night_only": true},
		{"id": "b", "type": "dummy", "east": 3.0, "north": 4.0, "yaw_deg": 0.0, "trigger_radius": 0.0, "night_only": false},
	]
	check(Placements.save("saved", original, directory) == OK, "保存できる")
	var text := FileAccess.get_file_as_string(directory + "/saved.json")
	check(not text.contains("night_only\": false") and not text.contains("trigger_radius\": 0") and text.contains("\"yaw_deg\": 45"), "空の値 (向き 0、距離 0、夜だけでない) は、書かない")
	var back := Placements.load_for("saved", directory)
	check(back.size() == 2 and back[0].id == "a" and is_equal_approx(back[0].east, 1.23) and is_equal_approx(back[0].north, -5.68) and back[0].night_only and back[0].trigger_radius == 12.0 and back[1].yaw_deg == 0.0, "書いたものを読み直すと、同じ (東西南北は、1 cm の丸め)")
	check(Placements.save("", original, directory) != OK, "world_id が空なら、保存しない")
	check(Placements.save("../escape", original, directory) != OK and Placements.save("a/b", original, directory) != OK and not FileAccess.file_exists(directory + "/../escape.json"), "world_id に / や .. が入っていれば、保存しない (別の場所へ書かない)")
	check(not FileAccess.file_exists(directory + "/saved.json.tmp"), "一時ファイルは、残らない")

	# 湧き直し (respawn_seconds): 省略は 0。負、数でない、大きすぎるものは、その項目を飛ばす。保存すると、0 は書かない
	_write("respawn.json", _doc([
		{"id": "none", "type": "skeleton", "east": 1.0, "north": 2.0},
		{"id": "two-min", "type": "skeleton", "east": 1.0, "north": 2.0, "respawn_seconds": 120},
		{"id": "negative", "type": "skeleton", "east": 1.0, "north": 2.0, "respawn_seconds": -5},
		{"id": "text", "type": "skeleton", "east": 1.0, "north": 2.0, "respawn_seconds": "120"},
		{"id": "huge", "type": "skeleton", "east": 1.0, "north": 2.0, "respawn_seconds": 99999},
	], "respawn"))
	var respawns := Placements.load_for("respawn", directory)
	check(respawns.map(func(i: Dictionary) -> String: return i.id) == ["none", "two-min"] and respawns[0].respawn_seconds == 0.0 and respawns[1].respawn_seconds == 120.0, "湧き直し: 省略は 0。負、数でない、大きすぎるものは、飛ばす")
	Placements.save("respawn_saved", respawns, directory)
	var respawn_text := FileAccess.get_file_as_string(directory + "/respawn_saved.json")
	check(respawn_text.count("respawn_seconds") == 1 and respawn_text.contains("120"), "保存すると、湧き直し 0 は書かず、120 だけ書く")
	var nest := {"respawn_seconds": 60.0}
	var far_player := Vector3(100.0, 0.0, 100.0)
	check(not Placements.nest_ready({}, 0, 999999, Vector3.ZERO, far_player), "湧き直しの設定がなければ、時間が経っても、湧き直さない (休むまで)")
	check(not Placements.nest_ready(nest, 0, 59000, Vector3.ZERO, far_player) and Placements.nest_ready(nest, 0, 60000, Vector3.ZERO, far_player), "倒してから 60 秒が経つと、湧き直す (59 秒では、まだ)")
	check(not Placements.nest_ready(nest, 0, 120000, Vector3.ZERO, Vector3(Placements.NEST_SAFE_DISTANCE - 1.0, 0.0, 0.0)) and Placements.nest_ready(nest, 0, 120000, Vector3.ZERO, Vector3(Placements.NEST_SAFE_DISTANCE + 1.0, 0.0, 0.0)), "プレイヤーが、巣の近く (%d m 以内) にいる間は、湧き直さない (目の前に、突然現れない)" % int(Placements.NEST_SAFE_DISTANCE))

	# リポジトリの配置データ: 篝火 (08OF3006) からの位置が、決めた通り (的は東へ 3.5 m、北へ 1 m。骸骨は西へ 7 m、北へ 9 m。魔法使いは西へ 9.5 m、北へ 11 m)
	var real := Placements.load_for("08OF3006-3ca2682b")
	var ids := real.map(func(i: Dictionary) -> String: return i.id)
	check(ids.size() == 9 and ids.has("dummy-1") and ids.has("skeleton-1") and ids.has("mage-1"), "リポジトリの配置データ (寒天林道) を読める (的 1、骸骨 5、魔法使い 3): %s" % [ids])
	var fire := Vector3(42532.75, -129077.25, 1112.502)  # 篝火 (測量座標)
	var tile_origin := Vector3(42400.25, -129299.75, 1061.53)
	var fire_local := Placements.local_xz({"east": fire.x, "north": fire.y}, tile_origin)
	for item in real:
		var at := Placements.local_xz(item, tile_origin) - fire_local
		if item.type != "dummy":
			check(at.length() > Bonfire.SAFE_RADIUS, "%s は、篝火の守り (%.0f m) の外にいる (%.1f m)" % [item.id, Bonfire.SAFE_RADIUS, at.length()])
		if item.id == "dummy-1":
			check(at.is_equal_approx(Vector2(3.5, -1.0)), "的は、篝火の東へ 3.5 m、北へ 1 m: %s" % [at])
		elif item.id == "skeleton-1":
			check(at.is_equal_approx(Vector2(-7.0, -9.0)), "骸骨 (skeleton-1) は、篝火の西へ 7 m、北へ 9 m: %s" % [at])
			check(is_equal_approx(item.trigger_radius, 20.0) and not item.night_only and is_equal_approx(item.respawn_seconds, 120.0), "骸骨 (skeleton-1) は、20 m まで近づくと現れる。昼も夜もいる。倒すと、120 秒で湧き直す")
		elif item.id == "mage-1":
			check(item.type == "skeleton_mage" and at.is_equal_approx(Vector2(-9.5, -11.0)), "魔法使い (mage-1) は、篝火の西へ 9.5 m、北へ 11 m: %s" % [at])
			check(item.night_only and is_equal_approx(item.trigger_radius, 25.0) and is_equal_approx(item.respawn_seconds, 180.0), "魔法使い (mage-1) は、夜だけ、25 m まで近づくと現れる。倒すと、180 秒で湧き直す")
		else:
			check(item.trigger_radius > 0.0 and item.respawn_seconds > 0.0 and (item.type == "skeleton" or (item.type == "skeleton_mage" and item.night_only)), "%s: 近づくと現れ、倒すと湧き直す巣 (魔法使いは、夜だけ)" % item.id)
	check(Placements.TYPES["skeleton_mage"].get("hostile", false) and Placements.TYPES["skeleton_mage"].get("respawn", false), "魔法使いは敵 (篝火の守りの中に置かない)。休むと、また現れる")
	var made: Node = Placements.TYPES["skeleton_mage"].create.call()
	check(made is SkeletonMage, "種類 skeleton_mage は、骸骨の魔法使いを作る")
	made.free()

	# 出る条件を読む: 省略すると、いつもいる (trigger_radius 0、night_only でない)。形が違えば、飛ばす
	_write("w3.json", _doc([
		{"id": "near", "type": "skeleton", "east": 1.0, "north": 2.0, "trigger_radius": 12, "night_only": true},
		{"id": "plain", "type": "skeleton", "east": 1.0, "north": 2.0},
		{"id": "negative", "type": "skeleton", "east": 1.0, "north": 2.0, "trigger_radius": -1.0},
		{"id": "text-radius", "type": "skeleton", "east": 1.0, "north": 2.0, "trigger_radius": "12"},
		{"id": "text-night", "type": "skeleton", "east": 1.0, "north": 2.0, "night_only": "yes"},
	], "w3"))
	var conditions := Placements.load_for("w3", directory)
	check(conditions.map(func(i: Dictionary) -> String: return i.id) == ["near", "plain"], "出る条件の形が違う項目 (負の距離、文字の距離、文字の夜) は、飛ばす: %s" % [conditions.map(func(i: Dictionary) -> String: return i.id)])
	if conditions.size() == 2:
		check(is_equal_approx(conditions[0].trigger_radius, 12.0) and conditions[0].night_only == true, "trigger_radius (整数も、数として) と night_only を読む")
		check(is_zero_approx(conditions[1].trigger_radius) and conditions[1].night_only == false, "省略すると、いつもいる (距離 0、夜だけではない)")

	# 現れる・消える: 近さは水平の距離。消えるのは、trigger_radius + DESPAWN_MARGIN より遠くへ離れた時
	var spot := Vector3.ZERO
	var near_item := {"trigger_radius": 12.0, "night_only": false}
	check(Placements.wants(near_item, spot, Vector3(11.0, 5.0, 0.0), false) and not Placements.wants(near_item, spot, Vector3(13.0, 0.0, 0.0), false), "近づくと現れる: 12 m の中で現れ、外では現れない (高さは見ない)")
	var leave_at := 12.0 + Placements.DESPAWN_MARGIN
	check(not Placements.should_leave(near_item, spot, Vector3(leave_at - 1.0, 0.0, 0.0), false) and Placements.should_leave(near_item, spot, Vector3(leave_at + 1.0, 0.0, 0.0), false), "離れて消えるのは、%.0f m より遠くへ行った時 (境目で、出たり消えたりしない)" % leave_at)
	var night_item := {"trigger_radius": 0.0, "night_only": true}
	check(Placements.wants(night_item, spot, Vector3(500.0, 0.0, 0.0), true) and not Placements.wants(night_item, spot, Vector3.ZERO, false), "夜だけの敵は、夜なら遠くでも現れ、昼は、すぐ近くでも現れない")
	check(Placements.should_leave(night_item, spot, Vector3.ZERO, false) and not Placements.should_leave(night_item, spot, Vector3.ZERO, true), "夜だけの敵は、朝になると消える")
	var both := {"trigger_radius": 12.0, "night_only": true}
	check(Placements.wants(both, spot, Vector3(5.0, 0.0, 0.0), true) and not Placements.wants(both, spot, Vector3(5.0, 0.0, 0.0), false) and not Placements.wants(both, spot, Vector3(20.0, 0.0, 0.0), true), "近さと夜を、合わせられる (夜に、近づいた時だけ)")
	var always := {"trigger_radius": 0.0, "night_only": false}
	check(Placements.wants(always, spot, Vector3(1000.0, 0.0, 0.0), false) and not Placements.should_leave(always, spot, Vector3(1000.0, 0.0, 0.0), false), "条件のない項目は、いつもいる (遠くても、昼でも)")
	check(Placements.TYPES.skeleton.get("hostile", false) and not Placements.TYPES.dummy.get("hostile", false), "骸骨は敵 (篝火の守りの中に置かない)。的は敵ではない (篝火の近くにも置ける)")
	var spot_at := Placements.position_of({"east": 1020.0, "north": 2010.0}, origin, Vector3(100.0, 0.0, -200.0))
	check(spot_at.is_equal_approx(Vector3(120.0, 0.0, -210.0)), "置く場所 (水平) は、タイルの座標に、タイルの位置を足したもの: %s" % [spot_at])

	# 篝火の守り: 半径 SAFE_RADIUS の中。外から中へは入れない。中から外へ出るのは、止めない
	var fire_node := Node3D.new()
	parent.add_child(fire_node)
	fire_node.global_position = Vector3(50.0, 3.0, 50.0)
	var fires := [fire_node]
	var edge := 50.0 + Bonfire.SAFE_RADIUS
	check(Bonfire.shelters(fires, Vector3(edge - 0.1, 0.0, 50.0)) and not Bonfire.shelters(fires, Vector3(edge + 0.1, 0.0, 50.0)), "篝火の守りは、半径 %.0f m (高さは見ない)" % Bonfire.SAFE_RADIUS)
	check(Bonfire.blocks_step(fires, Vector3(edge + 0.05, 0.0, 50.0), Vector3(edge - 0.05, 0.0, 50.0)), "守りの外から、中へは、入れない")
	check(not Bonfire.blocks_step(fires, Vector3(edge + 2.0, 0.0, 50.0), Vector3(edge + 1.0, 0.0, 50.0)), "守りの外で、篝火へ近づくのは、止めない")
	check(not Bonfire.blocks_step(fires, Vector3(55.0, 0.0, 50.0), Vector3(55.1, 0.0, 50.0)), "守りの中から、外へ向かうのは、止めない")
	check(not Bonfire.shelters([null], Vector3.ZERO) and not Bonfire.shelters([], Vector3.ZERO), "篝火がなければ、守りはない")

	parent.queue_free()
	await process_frame
	quit(1 if failures.size() > 0 else 0)
