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


# シェーダーのパラメーターの数値。設定されていない (null) 時は NAN (比較が false になる。空の値で、テストが止まらないように)
func _param(material: Material, key: String) -> float:
	var value: Variant = (material as ShaderMaterial).get_shader_parameter(key) if material is ShaderMaterial else null
	return float(value) if (value is float or value is int) else NAN


# 配列の i 番目。なければ null (範囲外で、テストが止まらないように)
func _at(list: Array, i: int) -> Variant:
	return list[i] if i < list.size() else null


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

	# シェーダーの約束 (ヘッドレスは描画しないので、コードの文字を見る): 両面描画、欠損は discard、境目の値は 欠損 < 点群
	check("cull_disabled" in shader.code, "シェーダーは、両面を描く (欠損の穴から、裏側が見える)")
	check("discard" in shader.code, "シェーダーは、欠損・点群化を discard で作る")
	var limits := {}
	for key in ["hole_limit", "point_limit"]:
		var found := RegEx.create_from_string("uniform float %s\\s*=\\s*([0-9.]+)\\s*;" % key).search(shader.code)
		limits[key] = float(found.get_string(1)) if found != null else NAN
	check(not is_nan(limits.hole_limit) and not is_nan(limits.point_limit) and limits.hole_limit > 0.0 and limits.hole_limit < limits.point_limit and limits.point_limit < 0.5, "境目の値は、0 < 欠損 < 点群 < 0.5 (点群の層が、消えない)")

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
		if not is_equal_approx(_param(applied, "amount"), 0.6) or not is_equal_approx(_param(applied, "seed"), 3.0):
			amount_ok = false
	check(all_ok, "付けた面は、全て専用の素材")
	check(texture_ok, "元のテクスチャを、引き継ぐ")
	check(amount_ok, "度合いと個体の番号が、素材に入る")
	var eyes: MeshInstance3D = model.find_child("Skeleton_Minion_Eyes", true, false)
	var eye_material := eyes.get_surface_override_material(0) as ShaderMaterial
	check(eye_material != null and eye_material.get_shader_parameter("emission_energy") == (originals[[eyes, 0]] as StandardMaterial3D).emission_energy_multiplier, "目の発光 (emission) を、引き継ぐ")

	# 粗さ・金属・基本色の引き継ぎ。発光が無効の素材には、発光の値を入れない (黒のまま)
	var carry_ok := true
	var emission_off_ok := true
	for pair: Array in _surfaces(model):
		var source: StandardMaterial3D = originals[pair]
		var applied := (pair[0] as MeshInstance3D).get_surface_override_material(pair[1]) as ShaderMaterial
		carry_ok = carry_ok and is_equal_approx(_param(applied, "roughness"), source.roughness)
		carry_ok = carry_ok and is_equal_approx(_param(applied, "metallic"), source.metallic)
		carry_ok = carry_ok and applied.get_shader_parameter("albedo") == source.albedo_color
		if not source.emission_enabled:
			emission_off_ok = emission_off_ok and applied.get_shader_parameter("emission_color") == null
	check(carry_ok, "粗さ・金属・基本色を、引き継ぐ")
	check(emission_off_ok, "発光が無効の素材には、発光の値を入れない")

	# --- 度合いの更新、二重に付けない ---
	var before := _shader_materials(model)
	var again := NullLook.apply(model, 0.3, 5.0)
	var after := _shader_materials(model)
	check(again == count, "付け直しても、同じ面の数")
	var same := before.size() == after.size()
	for i in mini(before.size(), after.size()):
		same = same and before[i] == after[i]
	check(same, "付け直しは、素材を作り直さず、度合いだけを更新する")
	check(is_equal_approx(_param(_at(after, 0), "amount"), 0.3), "度合いが更新される")
	check(is_equal_approx(_param(_at(after, 0), "seed"), 5.0), "個体の番号 (seed) も更新される")
	NullLook.apply(model, 7.0)
	check(is_equal_approx(_param(_at(_shader_materials(model), 0), "amount"), 1.0), "1 より大きい度合いは、1 に収める")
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

	# --- メッシュ全体の上書き素材 (material_override) があるモデル: 描画に使われる素材が、専用になる (面ごとの素材は、使われないため) ---
	var whole_model := _load_model(skeleton_path)
	var whole_mesh: MeshInstance3D = _surfaces(whole_model)[0][0]
	var whole := StandardMaterial3D.new()
	whole.albedo_color = Color.GREEN
	whole_mesh.material_override = whole
	var whole_count := NullLook.apply(whole_model, 0.8, 2.0)
	var active := whole_mesh.get_active_material(0)
	check(active is ShaderMaterial and (active as ShaderMaterial).shader == shader, "全体の上書きがあっても、描画に使われる素材は、専用になる")
	check(active is ShaderMaterial and (active as ShaderMaterial).get_shader_parameter("albedo") == Color.GREEN, "全体の上書きの色を、引き継ぐ")
	check(active is ShaderMaterial and is_equal_approx(_param(active, "amount"), 0.8), "全体の上書きにも、度合いが入る")
	check(whole_count == _surfaces(whole_model).size(), "全体の上書きのメッシュの面も、数に入る")
	var whole_again := whole_mesh.material_override
	NullLook.apply(whole_model, 0.4, 2.0)
	check(whole_again is ShaderMaterial and whole_mesh.material_override == whole_again and is_equal_approx(_param(whole_again, "amount"), 0.4), "付け直しは、素材を作り直さず、度合いだけを更新する (全体の上書き)")
	NullLook.clear(whole_model)
	check(whole_mesh.material_override == whole and whole_mesh.get_active_material(0) == whole, "clear で、全体の上書きが、元に戻る")
	check(not whole_mesh.has_meta(NullLook.META_OVERRIDE), "clear の後は、全体の上書きの記録も残らない")
	# 全体の上書きが、StandardMaterial3D 以外なら、触らない
	var other_whole := ShaderMaterial.new()
	other_whole.shader = Shader.new()
	whole_mesh.material_override = other_whole
	NullLook.apply(whole_model, 0.8)
	check(whole_mesh.material_override == other_whole, "全体の上書きが StandardMaterial3D 以外なら、そのまま")
	whole_mesh.material_override = null
	NullLook.clear(whole_model)
	whole_model.free()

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
	check(enemy_materials.size() > 0 and is_equal_approx(_param(enemy_materials[0], "amount"), 0.85), "null_amount を設定した敵には、付く")
	check(enemy_materials.size() > 0 and is_equal_approx(_param(enemy_materials[0], "seed"), float(null_enemy.get_instance_id() % 97)), "敵ごとの番号 (seed) が入る (個体で、穴の場所がずれる)")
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
