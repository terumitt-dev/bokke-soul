extends SceneTree

# 実行: godot --headless --path game --script res://tests/tree_collision_test.gd
# 木の幹の当たり判定を確かめる: プレイヤーの近くの木にだけ付く、遠い木は付かない、数の上限 (近い順)、タイルの位置を足す、
# 実際にぶつかって止まる、層 (プレイヤーと敵は、ぶつかる。カメラは、すり抜ける。魔法の弾の光線は、当たる)

var failures: Array[String] = []


func check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures.append(label)


func _frames(count: int) -> void:
	for i in count:
		await physics_frame


# 木の入った「世界」(位置を動かせるノード)。rows = [[東, 北, 標高, 高さ, 半径, 種類], ...]、origin_z = 標高の基準
func _world(position: Vector3, rows: Array, origin_z := 1000.0) -> Node3D:
	var world := Node3D.new()
	world.position = position
	world.set_meta(WorldLoader.FOREST_META, {"trees": rows, "origin_z": origin_z})
	root.add_child(world)
	return world


func _floor(size := 200.0) -> StaticBody3D:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(size * 2.0, 1.0, size * 2.0)
	shape.shape = box
	floor_body.add_child(shape)
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	root.add_child(floor_body)
	return floor_body


func _walker(mask: int) -> CharacterBody3D:
	var body := CharacterBody3D.new()
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.7
	shape.shape = capsule
	shape.position = Vector3(0.0, 0.85, 0.0)
	body.add_child(shape)
	body.collision_mask = mask
	root.add_child(body)
	return body


func _initialize() -> void:
	var target := Node3D.new()
	root.add_child(target)

	# 登録: 木の位置は、世界の位置を足したワールド座標 (東は +x、北は -z)。標高は、基準を引いて、世界の高さを足す
	var colliders := TreeColliders.new()
	root.add_child(colliders)
	colliders.setup(target)
	var world := _world(Vector3(100.0, 5.0, -200.0), [[10.0, 5.0, 1012.5, 12.0, 3.0, 0], [30.0, 25.0, 1000.0, 8.0, 2.0, 1]])
	await process_frame
	colliders.add_tile(world)
	check(colliders.tree_count == 2, "木を、2 本登録する")
	target.global_position = Vector3(110.0, 17.5, -205.0)  # 1 本目の木 (東 10、北 5) の、すぐそば
	colliders.refresh()
	check(colliders.active_count() == 1, "近くの木 (1 本) にだけ、当たり判定が付く (2 本目は、遠い): %d" % colliders.active_count())
	var body: StaticBody3D = colliders.get_child(0)
	var cylinder: CylinderShape3D = (body.get_child(0) as CollisionShape3D).shape
	check(body.global_position.is_equal_approx(Vector3(110.0, 5.0 + 12.5 + 6.0, -205.0)), "当たり判定の位置: 木の根元 (標高 12.5 + 世界の高さ 5) から、高さの半分の所: %s" % [body.global_position])
	check(is_equal_approx(cylinder.height, 12.0) and is_equal_approx(cylinder.radius, TreeColliders.TRUNK_BASE + 3.0 * TreeColliders.TRUNK_PER_CROWN), "円柱の高さは、木の高さ (12 m)。半径は、幹の太さ (%.2f m)" % cylinder.radius)
	check(body.collision_layer == TreeColliders.LAYER_BIT and body.collision_mask == 0, "当たり判定は、層 2 にあり、自分は何も見ない")

	# プレイヤーが動くと、付け替わる
	target.global_position = Vector3(130.0, 5.0, -225.0)  # 2 本目の木 (東 30、北 25) の、すぐそば
	colliders.refresh()
	var moved: StaticBody3D = colliders.get_child(0)
	check(colliders.active_count() == 1 and moved.global_position.x == 130.0 and moved.global_position.z == -225.0, "プレイヤーが動くと、近くの木へ、当たり判定が付け替わる (2 本目へ)")
	target.global_position = Vector3(500.0, 5.0, 500.0)
	colliders.refresh()
	check(colliders.active_count() == 0, "どの木からも遠い所では、当たり判定が付かない (使わない分は、切ってある)")

	# 数の上限: 近い順に、POOL_SIZE 本まで
	var many_rows: Array = []
	for i in TreeColliders.POOL_SIZE + 20:
		many_rows.append([float(i % 10) * 1.2, float(i / 10) * 1.2, 1000.0, 10.0, 2.0, 0])  # 東西 12 m x 南北 10 m ほどに、密集
	var crowded_world := _world(Vector3(1000.0, 0.0, 1000.0), many_rows)
	await process_frame
	var crowded := TreeColliders.new()
	root.add_child(crowded)
	crowded.setup(target)
	crowded.add_tile(crowded_world)
	target.global_position = Vector3(1006.0, 0.0, 994.0)  # 密集した所の、真ん中あたり
	crowded.refresh()
	check(crowded.tree_count == TreeColliders.POOL_SIZE + 20 and crowded.active_count() == TreeColliders.POOL_SIZE, "木が多くても、当たり判定は、上限 (%d) まで" % TreeColliders.POOL_SIZE)
	# 外れた木を、実際に特定する (付いている当たり判定の位置に、ない木)。付いた木のいちばん遠くより、外れた木のいちばん近くが、遠くなければならない
	var active_spots := {}
	var farthest := 0.0
	for pooled in crowded.get_children():
		if not (pooled.get_child(0) as CollisionShape3D).disabled:
			active_spots[Vector2(snappedf(pooled.global_position.x, 0.01), snappedf(pooled.global_position.z, 0.01))] = true
			farthest = maxf(farthest, Vector2(pooled.global_position.x - target.global_position.x, pooled.global_position.z - target.global_position.z).length())
	var nearest_skipped := INF
	var skipped := 0
	for row in many_rows:
		var spot := Vector2(snappedf(1000.0 + row[0], 0.01), snappedf(1000.0 - row[1], 0.01))
		if not active_spots.has(spot):
			skipped += 1
			nearest_skipped = minf(nearest_skipped, Vector2(spot.x - target.global_position.x, spot.y - target.global_position.z).length())
	check(skipped == 20 and nearest_skipped >= farthest - 0.01, "上限を超えた時は、近い木が残り、遠い木が外れる (外れた %d 本。残った木のいちばん遠く %.1f m、外れた木のいちばん近く %.1f m)" % [skipped, farthest, nearest_skipped])
	crowded.queue_free()

	# 世界がない、木のない世界は、何もしない
	var none := TreeColliders.new()
	root.add_child(none)
	none.setup(target)
	none.add_tile(Node3D.new())
	none.add_tile(_world(Vector3.ZERO, []))
	none.refresh()
	check(none.tree_count == 0 and none.active_count() == 0, "木のない世界は、何も登録しない")
	none.queue_free()

	# 実際にぶつかる: 地面の上を、木の幹へ向かって歩く。幹に止められる。層 2 を見ない体は、通り抜ける
	var ground := _floor()
	var scene_world := _world(Vector3.ZERO, [[0.0, -6.0, 1000.0, 10.0, 2.5, 0]])  # (0, 0, +6) に、木 (北が -z なので、北 -6 は、z = +6)
	await process_frame
	var walk_colliders := TreeColliders.new()
	root.add_child(walk_colliders)
	var walker := _walker(1 | TreeColliders.LAYER_BIT)
	walker.position = Vector3(0.0, 0.1, 0.0)
	walk_colliders.setup(walker)
	walk_colliders.add_tile(scene_world)
	var ghost := _walker(1)  # 層 1 だけを見る体 (カメラのアームのように)
	ghost.position = Vector3(0.0, 0.1, 0.0)
	ghost.collision_layer = 0
	for i in 150:
		walk_colliders.refresh()
		walker.velocity = Vector3(0.0, 0.0, 4.0)
		walker.move_and_slide()
		ghost.velocity = Vector3(0.0, 0.0, 4.0)
		ghost.move_and_slide()
		await physics_frame
	var stop := 6.0 - (TreeColliders.TRUNK_BASE + 2.5 * TreeColliders.TRUNK_PER_CROWN) - 0.4  # 幹の手前 (幹の半径と、体の半径の分)
	check(walker.position.z < 6.0 and absf(walker.position.z - stop) < 0.15, "幹に向かって歩くと、幹の手前で止まる (z = %.2f。幹の手前 %.2f)" % [walker.position.z, stop])
	check(ghost.position.z > 8.0, "層 1 だけを見る体 (カメラのアーム) は、幹を通り抜ける (z = %.2f)" % ghost.position.z)

	# 層: プレイヤーと敵は、層 2 を見る。カメラのアームは、層 1 のまま。魔法の弾の光線は、幹に当たる
	var player_scene: PackedScene = load("res://scenes/player.tscn")
	var player_probe: Node = player_scene.instantiate()
	var hud := Node.new()
	hud.name = "HUD"
	var message := Label.new()
	message.name = "Message"
	var prompt := Label.new()
	prompt.name = "Prompt"
	hud.add_child(message)
	hud.add_child(prompt)
	var holder := Node3D.new()
	holder.add_child(hud)
	holder.add_child(player_probe)
	root.add_child(holder)
	await process_frame
	check((player_probe.collision_mask & TreeColliders.LAYER_BIT) != 0 and (player_probe.collision_mask & 1) != 0, "プレイヤーは、層 1 (地形) と、層 2 (幹) の、両方にぶつかる")
	check((player_probe.arm.collision_mask & TreeColliders.LAYER_BIT) == 0, "カメラのアームは、層 2 を見ない (幹の後ろで、急に手前へ寄らない)")
	var enemy := Enemy.new()
	root.add_child(enemy)
	await process_frame
	check((enemy.collision_mask & TreeColliders.LAYER_BIT) != 0 and (enemy.collision_mask & 1) != 0, "敵も、幹にぶつかる")
	holder.queue_free()
	enemy.queue_free()
	var query := PhysicsRayQueryParameters3D.create(Vector3(0.0, 4.0, 0.0), Vector3(0.0, 4.0, 12.0))  # 魔法の弾と同じ (層を指定しない) 光線
	query.exclude = [walker.get_rid(), ghost.get_rid()]  # 光線の途中にいる、テスト用の体は、除く
	var hit := walker.get_world_3d().direct_space_state.intersect_ray(query)
	check(not hit.is_empty() and hit.collider is StaticBody3D and (hit.collider as StaticBody3D).collision_layer == TreeColliders.LAYER_BIT, "層を指定しない光線 (魔法の弾) は、幹に当たる")

	ground.queue_free()
	quit(1 if failures.size() > 0 else 0)
