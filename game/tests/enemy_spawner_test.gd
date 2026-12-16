extends SceneTree

# 実行: godot --headless --path game --script res://tests/enemy_spawner_test.gd
# 夜に、プレイヤーの周りへ湧く敵を確かめる: 夜だけ湧く、数の上限、場所 (周りの輪、地面の上、篝火の守りの外、ほかの敵から離れる)、
# 湧く種類、プレイヤーを探して来る、昼や遠くで消える (戦っていない敵だけ)、湧かない状況、間隔どおりに湧く

var failures: Array[String] = []
var directory := ProjectSettings.globalize_path("user://enemy_spawner_test")


func check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures.append(label)


func _frames(count: int) -> void:
	for i in count:
		await physics_frame


func _write_json(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()


# 東西 0〜300 m、南北 -300〜0 の、平らな地面 (10 m の格子)
func _write_flat_glb(path: String) -> void:
	var cells := 30
	var vertices := PackedVector3Array()
	for z in cells + 1:
		for x in cells + 1:
			vertices.append(Vector3(x * 10.0, 0.0, -300.0 + z * 10.0))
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


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _clear(spawner: EnemySpawner) -> void:
	for node in spawner.alive:
		if is_instance_valid(node):
			node.queue_free()
	spawner.alive.clear()


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(directory)
	var glb := directory + "/flat.glb"
	_write_flat_glb(glb)
	_write_json(directory + "/flat.json", {"origin": [1000.0, 2000.0, 0.0], "size": [300.0, 1.0, 300.0], "world_id": "spawn-flat", "name": "平らな地面"})
	var scene: Node = load("res://scenes/world_local.tscn").instantiate()
	var settings := GameSettings.new()
	settings.weather_enabled = false
	settings.time_mode = "fixed"
	settings.fixed_hour = 23.0  # 夜
	scene.get_node("DayNight").settings = settings
	var world: Node = scene.get_node("World")
	world.world_path = glb
	world.save_enabled = false
	world.placements_directory = directory + "/none"
	root.add_child(scene)
	await _frames(60)
	var player: CharacterBody3D = scene.get_node("Player")
	var day_night: DayNight = scene.get_node("DayNight")
	var spawner: EnemySpawner = world.spawner
	spawner.enabled = false  # 自分で、tick を呼ぶ (間隔の確認は、最後)
	spawner.rng.seed = 7
	check(spawner != null and world.is_night(), "(準備) 夜で、湧く仕組みがある")
	var fire: Node3D = world.find_child("StartBonfire", true, false)
	player.global_position = Vector3(180.0, 1.0, -150.0)  # 地面の中央より、東寄り (どの向きにも、輪が、地面に収まる)
	player.velocity = Vector3.ZERO
	await _frames(20)
	# 篝火は、始めた場所 (中央) にある。プレイヤーは、そこから離れた
	var origin_fire := fire.global_position

	# 夜: 1 体ずつ湧く。上限まで。上限に達したら、湧かない
	var spawned: Array[Node3D] = []
	for i in EnemySpawner.MAX_ALIVE:
		var node := spawner.tick()
		if node != null:
			spawned.append(node)
	check(spawned.size() == EnemySpawner.MAX_ALIVE, "夜は、上限 (%d 体) まで、1 回ずつ湧く: %d 体" % [EnemySpawner.MAX_ALIVE, spawned.size()])
	check(spawner.tick() == null and spawner._count_alive() == EnemySpawner.MAX_ALIVE, "上限に達したら、湧かない")
	check(spawned.all(func(n: Node3D) -> bool: return n.is_in_group("wandering") and n.is_in_group("enemy")), "湧いた敵は、敵であり、「湧いた敵」の印がある")

	# 場所: プレイヤーの周りの輪、地面の上、守りの外、ほかの敵から離れる
	var distances := spawned.map(func(n: Node3D) -> float: return _flat(n.global_position, player.global_position))
	check(distances.all(func(d: float) -> bool: return d >= EnemySpawner.MIN_DISTANCE - 0.01 and d <= EnemySpawner.MAX_DISTANCE + 0.01), "プレイヤーの周りの輪 (%d〜%d m) の上に湧く: %s" % [int(EnemySpawner.MIN_DISTANCE), int(EnemySpawner.MAX_DISTANCE), distances.map(func(d: float) -> String: return "%.1f" % d)])
	check(spawned.all(func(n: Node3D) -> bool: return absf(n.global_position.y - 0.05) < 0.2), "地面の上に湧く (高さ 0.05 m ほど)")
	var spaced := true
	for a in spawned:
		for b in spawned:
			if a != b and _flat(a.global_position, b.global_position) < EnemySpawner.SPACING:
				spaced = false
	check(spaced, "ほかの敵から、%d m 以上離れた所に湧く" % int(EnemySpawner.SPACING))
	var hunter := spawned[0] as Enemy
	check(is_equal_approx(hunter.detect_range, EnemySpawner.HUNT_DETECT_RANGE) and is_equal_approx(hunter.lose_range, EnemySpawner.HUNT_LOSE_RANGE) and hunter.detect_range > Enemy.DETECT_RANGE, "湧いた敵は、遠くから、プレイヤーを探して来る (見つける距離 %d m)" % int(hunter.detect_range))

	# 守りの外: 篝火のそばに立って、何度、場所を探しても、守りの中には湧かない
	_clear(spawner)
	player.global_position = origin_fire + Vector3(24.0, 1.0, 0.0)  # 篝火から 24 m。輪 (20〜32 m) が、篝火の守り (8 m) を、かすめる
	player.velocity = Vector3.ZERO
	await _frames(10)
	var inside := 0
	var found := 0
	for i in 300:
		var spot: Variant = spawner.pick_spot()
		if spot != null:
			found += 1
			if world.shelters(spot):
				inside += 1
	check(found > 200 and inside == 0, "篝火の守りの中には、湧かない (300 回探して、場所が見つかったのが %d 回、守りの中が %d 回)" % [found, inside])

	# 世界の外・地面のない所には、湧かない: 地面の端に立つ。輪の半分は、世界の外
	player.global_position = Vector3(5.0, 1.0, -150.0)
	player.velocity = Vector3.ZERO
	await _frames(10)
	var all_on_ground := true
	var tries := 0
	for i in 200:
		var spot: Variant = spawner.pick_spot()
		if spot != null:
			tries += 1
			all_on_ground = all_on_ground and not world.tile_at(spot).is_empty()
	check(tries > 50 and all_on_ground, "世界の外 (地面のない所) には、湧かない (見つかった %d 回は、全て地面の上)" % tries)

	# 種類: 剣士と魔法使いが、割合で混ざる
	player.global_position = Vector3(180.0, 1.0, -150.0)
	player.velocity = Vector3.ZERO
	await _frames(10)
	var mages := 0
	var skeletons := 0
	for i in 40:
		var node := spawner.spawn_at(player.global_position + Vector3(25.0, 0.0, 0.0))
		if node is SkeletonMage:
			mages += 1
		else:
			skeletons += 1
		node.queue_free()
		spawner.alive.clear()
	check(mages > 0 and skeletons > 0 and mages < skeletons, "剣士と魔法使いが混ざり、剣士のほうが多い (剣士 %d、魔法使い %d)" % [skeletons, mages])
	await _frames(3)

	# 倒れた敵は、数に入れない (倒すと、次が湧く)
	_clear(spawner)
	await _frames(3)
	for i in EnemySpawner.MAX_ALIVE:
		spawner.tick()
	var victim := spawner.alive[0] as Enemy
	victim.take_damage(1000.0, player)
	check(spawner._count_alive() == EnemySpawner.MAX_ALIVE - 1 and spawner.tick() != null, "倒すと、数から外れ、次が湧く")
	_clear(spawner)
	await _frames(3)

	# プレイヤーを探して来る: 湧いた敵は、離れていても、追ってくる
	var chaser := spawner.spawn_at(player.global_position + Vector3(25.0, 0.0, 0.0)) as Enemy
	await create_timer(1.0).timeout
	check(chaser.state == Enemy.State.CHASE, "湧いた敵は、25 m 離れていても、プレイヤーを見つけて、追ってくる")
	_clear(spawner)
	await _frames(3)

	# 遠く離れた、戦っていない敵は、消える。戦っている敵は、消えない
	var far_calm := spawner.spawn_at(Vector3(40.0, 0.05, -40.0)) as Enemy  # プレイヤー (180、-150) から、150 m ほど離れた所
	far_calm.detect_range = 1.0
	var far_busy := spawner.spawn_at(Vector3(40.0, 0.05, -60.0)) as Enemy
	far_busy.detect_range = 1.0
	far_busy.state = Enemy.State.STAGGER  # 戦っている最中 (待っていない)
	spawner.tick()
	await _frames(3)
	check(not is_instance_valid(far_calm) or far_calm.is_queued_for_deletion(), "遠く (%d m 超) に離れた、待っている敵は、消える" % int(EnemySpawner.DESPAWN_DISTANCE))
	check(is_instance_valid(far_busy) and not far_busy.is_queued_for_deletion(), "遠くでも、戦っている途中の敵は、消えない")
	_clear(spawner)
	await _frames(3)

	# 昼: 湧かない。待っている敵は、消える
	spawner.tick()
	spawner.tick()
	var day_calm := spawner.alive[0] as Enemy
	day_calm.detect_range = 1.0  # 見つけない (待ったまま)
	day_night.time.jump(12.0)  # 23 時 → 11 時
	await create_timer(0.3).timeout
	check(not world.is_night(), "(準備) 昼になった")
	check(spawner.tick() == null, "昼は、湧かない")
	await _frames(3)
	check(not is_instance_valid(day_calm) or day_calm.is_queued_for_deletion(), "昼になると、待っている敵は、消える")
	day_night.time.jump(12.0)  # 夜に戻す
	await create_timer(0.3).timeout
	check(world.is_night(), "(準備) 夜に戻した")
	_clear(spawner)
	await _frames(3)

	# 配置の編集を始めると、湧いた敵も、止まる (追わない、攻撃しない)。終えると、動き出す
	var editing_enemy := spawner.spawn_at(player.global_position + Vector3(25.0, 0.0, 0.0)) as Enemy
	world.edit_begin()
	check(editing_enemy.process_mode == Node.PROCESS_MODE_DISABLED, "配置の編集を始めると、夜に湧いた敵も止まる")
	world.edit_end()
	check(editing_enemy.process_mode != Node.PROCESS_MODE_DISABLED, "編集を終えると、湧いた敵は、動ける")
	var names := {}
	for i in 5:
		names[spawner.spawn_at(player.global_position + Vector3(25.0, 0.0, 0.0) + Vector3(float(i) * 6.0, 0.0, 0.0)).name] = true
	check(names.size() == 5, "同じ時に湧いた敵でも、名前が重ならない")
	_clear(spawner)
	await _frames(3)

	# 湧かない状況: 倒れている、位置の取り直し、一覧、場面の移動、編集
	var blocked := {}
	player.dead = true
	blocked["倒れている間"] = spawner.tick() == null
	player.dead = false
	player.rescanning = true
	blocked["位置を取り直している間"] = spawner.tick() == null
	player.rescanning = false
	player.input_blocked = true
	blocked["一覧などを開いている間"] = spawner.tick() == null
	player.input_blocked = false
	world._traveling = true
	blocked["場面を移っている間"] = spawner.tick() == null
	world._traveling = false
	world.editing = true
	blocked["配置を編集している間"] = spawner.tick() == null
	world.editing = false
	check(blocked.values().all(func(b: bool) -> bool: return b), "湧かない状況: %s" % [blocked.keys()])
	check(spawner.tick() != null, "(準備) 状況が戻ると、また湧く")
	_clear(spawner)
	await _frames(3)

	# 間隔: 自動で、INTERVAL 秒ごとに湧く。enabled = false の間は、湧かない
	spawner.enabled = false
	spawner._process(100.0)
	check(spawner.alive.is_empty(), "enabled = false の間は、時間が経っても、湧かない")
	spawner.enabled = true
	spawner._timer = 0.0
	spawner._process(EnemySpawner.INTERVAL - 0.1)
	check(spawner.alive.is_empty(), "間隔 (%d 秒) が経つまでは、湧かない" % int(EnemySpawner.INTERVAL))
	spawner._process(0.2)
	check(spawner.alive.size() == 1, "間隔が経つと、1 体湧く")

	scene.queue_free()
	await process_frame
	quit(1 if failures.size() > 0 else 0)
