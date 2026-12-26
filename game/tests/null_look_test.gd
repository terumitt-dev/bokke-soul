extends SceneTree

# 実行: godot --headless --path game --script res://tests/null_look_test.gd
# 未観測 (NULL) の見た目 (NullLook) を確かめる: 元の素材 (テクスチャ、色、発光) を引き継ぐ、度合いの更新と範囲、元に戻せる、
# 二重に付けない、専用にできない素材は触らない、骨格とアニメーションに触らない、敵 (Enemy) と、配置の種類 skeleton_null に繋がっている。
# ヘッドレスでは、シェーダーを描画しないので、描画の文法は、ここでは確かめられない (窓を出して、描いて確かめる)。

var failures: Array[String] = []


func check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures.append(label)


func _frames(count: int) -> void:
	for i in count:
		await physics_frame


func _load_model(path: String) -> Node:
	return (load(path) as PackedScene).instantiate()


# 全ての面 (メッシュ、面の番号) を集める
func _surfaces(node: Node) -> Array:
	var found := []
	for mesh: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		for surface in mesh.mesh.get_surface_count():
			found.append([mesh, surface])
	return found


func _shader_materials(node: Node) -> Array[ShaderMaterial]:
	var found: Array[ShaderMaterial] = []
	for pair: Array in _surfaces(node):
		var material := (pair[0] as MeshInstance3D).get_surface_override_material(pair[1])
		if material is ShaderMaterial:
			found.append(material)
	return found


func _init() -> void:
	var skeleton_path := "res://assets/characters/kaykit_skeletons/Skeleton_Minion.glb"

	# --- シェーダー ---
	var shader: Shader = load(NullLook.SHADER_PATH)
	check(shader != null, "シェーダーが読み込める")
	var uniform_names := []
	for uniform: Dictionary in shader.get_shader_uniform_list():
		uniform_names.append(uniform.name)
	for needed in ["amount", "seed", "albedo_texture", "albedo", "emission_color", "hole_limit", "point_limit", "dot_density"]:
		check(needed in uniform_names, "シェーダーに %s がある" % needed)

	# --- 付ける: 元の素材を引き継ぐ ---
	var model := _load_model(skeleton_path)
	var originals := {}  # 面 → 元の素材
	for pair: Array in _surfaces(model):
		originals[pair] = (pair[0] as MeshInstance3D).get_active_material(pair[1])
	var total := _surfaces(model).size()
	var count := NullLook.apply(model, 0.6, 3.0)
	check(count == total and count > 0, "全ての面に付く (%d 面)" % count)
	var all_ok := true
	var texture_ok := true
	var amount_ok := true
	for pair: Array in _surfaces(model):
		var mesh: MeshInstance3D = pair[0]
		var applied := mesh.get_surface_override_material(pair[1])
		var source: StandardMaterial3D = originals[pair]
		if not (applied is ShaderMaterial and applied.shader == shader):
			all_ok = false
			continue
		if applied.get_shader_parameter("albedo_texture") != source.albedo_texture:
			texture_ok = false
		if not is_equal_approx(applied.get_shader_parameter("amount"), 0.6) or not is_equal_approx(applied.get_shader_parameter("seed"), 3.0):
			amount_ok = false
	check(all_ok, "付けた面は、全て専用の素材")
	check(texture_ok, "元のテクスチャを、引き継ぐ")
	check(amount_ok, "度合いと個体の番号が、素材に入る")
	var eyes: MeshInstance3D = model.find_child("Skeleton_Minion_Eyes", true, false)
	var eye_material := eyes.get_surface_override_material(0) as ShaderMaterial
	check(eye_material != null and eye_material.get_shader_parameter("emission_energy") == (originals[[eyes, 0]] as StandardMaterial3D).emission_energy_multiplier, "目の発光 (emission) を、引き継ぐ")

	# --- 度合いの更新、二重に付けない ---
	var before := _shader_materials(model)
	var again := NullLook.apply(model, 0.3, 5.0)
	var after := _shader_materials(model)
	check(again == count, "付け直しても、同じ面の数")
	var same := before.size() == after.size()
	for i in mini(before.size(), after.size()):
		same = same and before[i] == after[i]
	check(same, "付け直しは、素材を作り直さず、度合いだけを更新する")
	check(is_equal_approx(after[0].get_shader_parameter("amount"), 0.3), "度合いが更新される")
	NullLook.apply(model, 7.0)
	check(is_equal_approx(_shader_materials(model)[0].get_shader_parameter("amount"), 1.0), "1 より大きい度合いは、1 に収める")
	# 付け直しても、元の素材は、失われない (元に戻せる)
	NullLook.clear(model)
	var restored := true
	for pair: Array in _surfaces(model):
		restored = restored and (pair[0] as MeshInstance3D).get_active_material(pair[1]) == originals[pair]
		restored = restored and (pair[0] as MeshInstance3D).get_surface_override_material(pair[1]) == null
	check(restored, "clear で、元の素材に戻る (上書きも消える)")
	check(_shader_materials(model).is_empty(), "clear の後は、専用の素材が残らない")
	check(not (_surfaces(model)[0][0] as MeshInstance3D).has_meta(NullLook.META_ORIGINAL), "clear の後は、記録も残らない")

	# --- 0 以下、NaN は、元に戻す ---
	NullLook.apply(model, 0.5)
	check(NullLook.apply(model, 0.0) == 0 and _shader_materials(model).is_empty(), "度合い 0 は、元に戻す")
	NullLook.apply(model, 0.5)
	check(NullLook.apply(model, NAN) == 0 and _shader_materials(model).is_empty(), "度合いが NaN でも、壊れず、元に戻す")
	check(NullLook.apply(null, 0.5) == 0, "モデルがなくても、壊れない")
	NullLook.clear(null)
	check(true, "clear(null) で、壊れない")

	# --- 元から、上書き素材がある面は、clear でそれに戻る ---
	var custom_model := _load_model(skeleton_path)
	var first: MeshInstance3D = _surfaces(custom_model)[0][0]
	var custom := StandardMaterial3D.new()
	custom.albedo_color = Color.RED
	first.set_surface_override_material(0, custom)
	NullLook.apply(custom_model, 0.5)
	var converted := first.get_surface_override_material(0) as ShaderMaterial
	check(converted != null and converted.get_shader_parameter("albedo") == Color.RED, "上書き素材の色も、引き継ぐ")
	NullLook.clear(custom_model)
	check(first.get_surface_override_material(0) == custom, "clear で、元の上書き素材に戻る")
	custom_model.free()

	# --- 専用にできない素材 (StandardMaterial3D 以外) は、触らない ---
	var odd_model := _load_model(skeleton_path)
	var odd: MeshInstance3D = _surfaces(odd_model)[0][0]
	var other := ShaderMaterial.new()
	other.shader = Shader.new()
	odd.set_surface_override_material(0, other)
	var odd_count := NullLook.apply(odd_model, 0.5)
	check(odd.get_surface_override_material(0) == other, "StandardMaterial3D 以外の素材は、そのまま")
	check(odd_count == _surfaces(odd_model).size() - 1, "触らなかった面は、数に入らない")
	odd.set_surface_override_material(0, null)  # ヘッドレスの描画ダミーは、シェーダー素材を付けたまま解放すると、警告を出す (動作の失敗ではない)。外してから解放する
	NullLook.clear(odd_model)
	odd_model.free()

	# --- 骨格とアニメーションに、触らない ---
	var rig := _load_model(skeleton_path)
	var skeleton: Skeleton3D = rig.find_children("*", "Skeleton3D", true, false)[0]
	var player: AnimationPlayer = rig.find_children("*", "AnimationPlayer", true, false)[0]
	var bones := skeleton.get_bone_count()
	var animations := player.get_animation_list().size()
	var node_count := rig.find_children("*", "", true, false).size()
	var skins := []
	for pair: Array in _surfaces(rig):
		skins.append((pair[0] as MeshInstance3D).skin)
	NullLook.apply(rig, 0.9)
	var same_skins := true
	for i in _surfaces(rig).size():
		same_skins = same_skins and (_surfaces(rig)[i][0] as MeshInstance3D).skin == skins[i]
	check(skeleton.get_bone_count() == bones and player.get_animation_list().size() == animations, "骨と、アニメーションの数は、変わらない")
	check(rig.find_children("*", "", true, false).size() == node_count, "ノードの数 (構造) は、変わらない")
	check(same_skins, "スキン (骨との結びつき) は、変わらない")
	check(animations > 0 and player.has_animation("Idle"), "アニメーション (Idle) が、そのまま使える")
	NullLook.clear(rig)  # (同上)
	rig.free()

	# --- 敵 (Enemy) ---
	var plain := Enemy.new()
	root.add_child(plain)
	var null_enemy := Enemy.new()
	null_enemy.null_amount = 0.85
	root.add_child(null_enemy)
	await _frames(3)
	check(_shader_materials(plain).is_empty(), "ふつうの敵には、付かない")
	var body := null_enemy.get_node("Model")
	var enemy_materials := _shader_materials(body)
	check(enemy_materials.size() > 0 and is_equal_approx(enemy_materials[0].get_shader_parameter("amount"), 0.85), "null_amount を設定した敵には、付く")
	var weapon := body.find_child("Weapon", true, false)
	check(weapon != null and not _shader_materials(weapon).is_empty(), "持っている武器にも、付く (体だけが欠けて、武器が実体で残らない)")
	check(null_enemy.max_health == plain.max_health and null_enemy.speed == plain.speed, "強さは、ふつうの剣士と同じ (見た目だけ)")
	plain.queue_free()
	null_enemy.queue_free()

	# --- 配置の種類 ---
	check(Placements.TYPES.has("skeleton_null"), "配置の種類 skeleton_null が登録されている")
	var entry: Dictionary = Placements.TYPES["skeleton_null"]
	check(entry.get("hostile", false) and entry.get("respawn", false), "skeleton_null は、敵で、休むと現れ直す")
	var made: Node3D = entry.create.call()
	check(made is Enemy and (made as Enemy).null_amount > 0.0 and (made as Enemy).null_amount <= 1.0, "skeleton_null は、未観測の度合いが付いた敵を作る")
	made.free()
	var item := Placements._validated({"id": "null-1", "type": "skeleton_null", "east": 10.0, "north": -20.0}, {})
	check(not item.is_empty() and item.type == "skeleton_null", "配置のデータで、skeleton_null を置ける")

	model.free()
	print("\n%d 件失敗" % failures.size() if not failures.is_empty() else "\n全て成功")
	quit(1 if not failures.is_empty() else 0)
