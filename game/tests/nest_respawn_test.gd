extends SceneTree

# 実行: godot --headless --path game --script res://tests/nest_respawn_test.gd
# 巣ごとの湧き直し (respawn_seconds) を確かめる: 倒してから、その秒数が経ち、プレイヤーが遠ければ、休まなくても、巣に現れ直す。
# 近ければ、現れ直さない。設定がない巣は、休むまで、現れ直さない

var failures: Array[String] = []
var directory := ProjectSettings.globalize_path("user://nest_respawn_test")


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


# 東西 0〜200 m、南北 -200〜0 の、平らな地面 (5 m の格子)
func _write_flat_glb(path: String) -> void:
	var cells := 40
	var vertices := PackedVector3Array()
	for z in cells + 1:
		for x in cells + 1:
			vertices.append(Vector3(x * 5.0, 0.0, -200.0 + z * 5.0))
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


func _placed(scene: Node, id: String) -> Node:
	for node in scene.find_children("*", "Node3D", true, false):
		if node.has_meta("placement_id") and node.get_meta("placement_id") == id and not node.is_queued_for_deletion():
			return node
	return null


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(directory)
	var glb := directory + "/flat.glb"
	_write_flat_glb(glb)
	_write_json(directory + "/flat.json", {"origin": [1000.0, 2000.0, 0.0], "size": [200.0, 1.0, 200.0], "world_id": "nest-flat", "name": "平らな地面"})
	var placements_dir := directory + "/placements"
	DirAccess.make_dir_recursive_absolute(placements_dir)
	# 巣 2 つ: 西の端 (東 10、北 10) は、2 秒で湧き直す。東の端 (東 190、北 10) は、設定なし (休むまで)
	_write_json(placements_dir + "/nest-flat.json", {"version": 1, "world_id": "nest-flat", "items": [
		{"id": "nest-1", "type": "skeleton", "east": 1010.0, "north": 2010.0, "respawn_seconds": 2.0},
		{"id": "plain-1", "type": "skeleton", "east": 1190.0, "north": 2010.0},
	]})
	var scene: Node = load("res://scenes/world_local.tscn").instantiate()
	var settings := GameSettings.new()
	settings.weather_enabled = false
	settings.time_mode = "fixed"
	settings.fixed_hour = 12.0
	scene.get_node("DayNight").settings = settings
	var world: Node = scene.get_node("World")
	world.world_path = glb
	world.save_enabled = false
	world.placements_directory = placements_dir
	root.add_child(scene)
	await _frames(60)
	var player: CharacterBody3D = scene.get_node("Player")
	var tile: Dictionary = world._tiles[0]
	var nest_at := Vector3(10.0, 0.0, -10.0)
	var far_spot := Vector3(150.0, 1.0, -150.0)  # 巣から、遠く (190 m)
	player.global_position = far_spot
	player.velocity = Vector3.ZERO
	await create_timer(0.6).timeout
	var first := _placed(scene, "nest-1")
	check(first != null and _placed(scene, "plain-1") != null, "(準備) 巣の敵が、2 体いる")

	# 倒す: 2 秒が経つまでは、現れ直さない。経って、プレイヤーが遠ければ、休まなくても、現れ直す
	(first as Enemy).take_damage(1000.0, player)
	check(tile.defeated.has("nest-1") and tile.defeated["nest-1"] is int, "倒すと、倒した時刻が記録される")
	await create_timer(1.6).timeout
	check(_placed(scene, "nest-1") == null, "倒した敵は、消えている。2 秒が経つまでは、現れ直さない")
	await create_timer(1.2).timeout  # 倒してから 2.8 秒以上
	var again := _placed(scene, "nest-1")
	check(again != null and again != first and not tile.defeated.has("nest-1"), "2 秒が経ち、プレイヤーが遠ければ、休まなくても、巣に現れ直す")
	check(again != null and again.global_position.distance_to(Vector3(nest_at.x, again.global_position.y, nest_at.z)) < 0.5, "現れ直す場所は、巣 (置いた場所)")
	check((again as Enemy).health == Enemy.MAX_HEALTH, "現れ直した敵は、体力が満タン")

	# 設定のない巣は、時間が経っても、現れ直さない (休むまで)
	var plain := _placed(scene, "plain-1")
	(plain as Enemy).take_damage(1000.0, player)
	await create_timer(4.0).timeout
	check(_placed(scene, "plain-1") == null and tile.defeated.has("plain-1"), "湧き直しの設定がない巣は、時間が経っても、現れ直さない (休むまで)")
	world.player.rested.emit(player.global_position)  # 休む
	await _frames(5)
	check(_placed(scene, "plain-1") != null, "休むと、現れ直す (これまでどおり)")

	# プレイヤーが巣の近くにいる間は、2 秒が経っても、現れ直さない。遠ざかると、現れ直す
	var current := _placed(scene, "nest-1")
	player.global_position = Vector3(nest_at.x + 20.0, 1.0, nest_at.z)  # 巣から 20 m (30 m 以内)
	player.velocity = Vector3.ZERO
	(current as Enemy).take_damage(1000.0, player)
	await create_timer(3.4).timeout
	check(_placed(scene, "nest-1") == null and tile.defeated.has("nest-1"), "プレイヤーが、巣の近く (20 m) にいる間は、時間が経っても、現れ直さない")
	player.global_position = far_spot
	player.velocity = Vector3.ZERO
	await create_timer(0.8).timeout
	check(_placed(scene, "nest-1") != null, "プレイヤーが遠ざかると、現れ直す")

	scene.queue_free()
	await process_frame
	quit(1 if failures.size() > 0 else 0)
