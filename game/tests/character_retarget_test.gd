extends SceneTree

# 実行: godot --headless --path game --script res://tests/character_retarget_test.gd
# 動きの付け替え (CharacterRetarget) と、手元のモデルを主人公として読む (CharacterModel の external_model_path) を確かめる。
# 手元のモデル (放浪者) は、リポジトリにないので、合成した骨格と、KayKit 同士の付け替えで確かめる:
#   - 合成した骨格: 先が A ポーズ、元が T ポーズでも、腕の向きが、元と同じ向きになる (向きを揃えてから、差分を掛ける)。腰の移動の拡大、対応しない骨、エラー
#   - KayKit → KayKit (同じ骨格): 付け替えた動きが、元の姿勢を、そのまま再現する (差分の計算が、正しい)
#   - 剣を握る手の補正、頂点から刃の向き、背の高さ、対応表の探し方
#   - 読み込み: 手元のモデルが読めない、骨格が合わない時は、既定のモデルに戻る。合う時は、付け替えた動きで、武器を持たせ直さない

var failures: Array[String] = []
const KAYKIT := "res://assets/characters/kaykit/Rogue_Hooded.glb"
const MINION := "res://assets/characters/kaykit_skeletons/Skeleton_Minion.glb"


func check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures.append(label)


func _near(a: Vector3, b: Vector3, tolerance := 0.001) -> bool:
	return a.distance_to(b) < tolerance


# 骨 name を足す。rest: 親から見た変換
func _bone(skeleton: Skeleton3D, bone_name: String, parent: int, rest: Transform3D) -> int:
	skeleton.add_bone(bone_name)
	var i := skeleton.get_bone_count() - 1
	skeleton.set_bone_parent(i, parent)
	skeleton.set_bone_rest(i, rest)
	skeleton.set_bone_pose_position(i, rest.origin)
	skeleton.set_bone_pose_rotation(i, rest.basis.get_rotation_quaternion())
	return i


# 骨格 + AnimationPlayer を持つ、合成のモデル。経路は "Skeleton3D:骨"
func _rig() -> Dictionary:
	var model := Node3D.new()
	var skeleton := Skeleton3D.new()
	skeleton.name = "Skeleton3D"
	model.add_child(skeleton)
	var player := AnimationPlayer.new()
	player.name = "AnimationPlayer"
	model.add_child(player)
	root.add_child(model)
	return {"model": model, "skeleton": skeleton, "player": player}


# y 軸が direction を向く基底 (z 軸まわりの回転。direction は、xy 平面の中)
func _basis_y_to(direction: Vector3) -> Basis:
	return Basis(Quaternion(Vector3.UP, direction.normalized()))


func _init() -> void:
	await process_frame  # 場面の木が動き出すのを待つ (始まる前は、ノードの位置を取れない)
	# ============ 合成した骨格: 元は T ポーズの腕 (+x)、先は A ポーズの腕 (斜め下) ============
	var source := _rig()
	var s_sk: Skeleton3D = source.skeleton
	var s_root := _bone(s_sk, "s_root", -1, Transform3D.IDENTITY)
	var s_hip := _bone(s_sk, "s_hip", s_root, Transform3D(Basis.IDENTITY, Vector3(0, 1, 0)))
	var s_chest := _bone(s_sk, "s_chest", s_hip, Transform3D(Basis.IDENTITY, Vector3(0, 0.5, 0)))
	var s_arm := _bone(s_sk, "s_arm", s_chest, Transform3D(_basis_y_to(Vector3.RIGHT), Vector3(0.5, 0.3, 0)))
	var target := _rig()
	var t_sk: Skeleton3D = target.skeleton
	var t_root := _bone(t_sk, "t_root", -1, Transform3D.IDENTITY)
	var t_hip := _bone(t_sk, "t_hip", t_root, Transform3D(Basis.IDENTITY, Vector3(0, 2, 0)))
	var t_chest := _bone(t_sk, "t_chest", t_hip, Transform3D(Basis.IDENTITY, Vector3(0, 1.0, 0)))
	var a_pose_direction := Vector3(0.5, -0.866, 0.0).normalized()
	var t_arm := _bone(t_sk, "t_arm", t_chest, Transform3D(_basis_y_to(a_pose_direction), Vector3(0.9, 0.6, 0)))
	_bone(t_sk, "t_extra", t_chest, Transform3D(Basis.IDENTITY, Vector3(0.3, 0.2, 0.1)))  # 対応しない骨
	var profile := {"bones": {"t_hip": "s_hip", "t_chest": "s_chest", "t_arm": "s_arm"}, "hip": "t_hip"}

	# 元の動き: 腕を、レストから z 軸まわりに 90° 回す (+x → +y。真上を向く)。腰も、動く
	var raise := Animation.new()
	raise.length = 1.0
	raise.loop_mode = Animation.LOOP_LINEAR
	var arm_track := raise.add_track(Animation.TYPE_ROTATION_3D)
	raise.track_set_path(arm_track, NodePath("Skeleton3D:s_arm"))
	var arm_rest: Basis = s_sk.get_bone_rest(s_arm).basis
	raise.rotation_track_insert_key(arm_track, 0.0, arm_rest.get_rotation_quaternion())
	raise.rotation_track_insert_key(arm_track, 1.0, (Basis(Vector3.BACK, PI / 2.0) * arm_rest).get_rotation_quaternion())
	var hip_track := raise.add_track(Animation.TYPE_POSITION_3D)
	raise.track_set_path(hip_track, NodePath("Skeleton3D:s_hip"))
	raise.position_track_insert_key(hip_track, 0.0, Vector3(0, 1, 0))
	raise.position_track_insert_key(hip_track, 1.0, Vector3(0.2, 1.1, 0))
	# もう 1 つの動き: 腕を、y 軸まわりに 90° 回す (+x → -z)。レストの回転 (z 軸まわり) と、軸が違う (掛ける順序を、間違えると、結果が変わる)
	var turn := Animation.new()
	turn.length = 1.0
	var turn_track := turn.add_track(Animation.TYPE_ROTATION_3D)
	turn.track_set_path(turn_track, NodePath("Skeleton3D:s_arm"))
	turn.rotation_track_insert_key(turn_track, 0.0, arm_rest.get_rotation_quaternion())
	turn.rotation_track_insert_key(turn_track, 1.0, (Basis(Vector3.UP, PI / 2.0) * arm_rest).get_rotation_quaternion())
	var lib := AnimationLibrary.new()
	lib.add_animation("raise", raise)
	lib.add_animation("turn", turn)
	(source.player as AnimationPlayer).add_animation_library("", lib)

	var result := CharacterRetarget.bake_all(s_sk, source.player, t_sk, target.player, profile, ["raise", "turn", "nothing"], {"horizontal_scale": 0.5})
	check(result.error == "" and result.baked == ["raise", "turn"], "付け替えが成功する")
	check(result.missing == ["nothing"], "元にない動きは、missing に入る (壊れない)")
	var baked: Animation = (target.player as AnimationPlayer).get_animation("raise")
	check(baked != null and is_equal_approx(baked.length, 1.0) and baked.loop_mode == Animation.LOOP_LINEAR, "長さと、繰り返しの設定を引き継ぐ")

	var pose0 := CharacterRetarget.pose_at(t_sk, baked, 0.0)
	var pose1 := CharacterRetarget.pose_at(t_sk, baked, 1.0)
	var direction0 := pose0[t_arm].basis.orthonormalized().y
	var direction1 := pose1[t_arm].basis.orthonormalized().y
	check(_near(direction0, Vector3.RIGHT), "先が A ポーズでも、元のレスト (T ポーズ) の腕の向き (+x) になる (向きを揃えてから、差分を掛ける)")
	check(_near(direction1, Vector3.UP), "元が腕を 90° 上げると、先の腕も、真上を向く")
	check(not _near(direction0, a_pose_direction), "先の元の A ポーズの向きのままには、ならない")
	var turned := CharacterRetarget.pose_at(t_sk, (target.player as AnimationPlayer).get_animation("turn"), 1.0)
	check(_near(turned[t_arm].basis.orthonormalized().y, Vector3(0, 0, -1)), "レストと違う軸の回転 (y 軸まわり) でも、元と同じ向きになる (差分を掛ける順序が、正しい)")
	var hip0 := pose0[t_hip].origin
	var hip1 := pose1[t_hip].origin
	check(is_equal_approx(hip0.y, 2.0) and is_equal_approx(hip0.x, 0.0), "腰: 動かない時は、先のレストの位置")
	check(is_equal_approx(hip1.y, 2.0 + 0.1 * 2.0), "腰の縦の移動は、脚の長さの比 (先の高さ 2 ÷ 元の高さ 1) で拡大する")
	check(is_equal_approx(hip1.x, 0.2 * 0.5), "腰の水平の移動は、horizontal_scale 倍 (拡大しない)")
	var extra: int = t_sk.find_bone("t_extra")
	check(_near(pose1[extra].origin - pose1[t_chest].origin, Vector3(0.3, 0.2, 0.1)) and _near(pose1[extra].basis.y, pose1[t_chest].basis.y), "対応しない骨は、親について、レストのまま動く")

	# 付け直し: 同じ名前は、置き換える (増えない)
	CharacterRetarget.bake_all(s_sk, source.player, t_sk, target.player, profile, ["raise"], {"horizontal_scale": 1.0})
	var replaced := CharacterRetarget.pose_at(t_sk, (target.player as AnimationPlayer).get_animation("raise"), 1.0)
	check((target.player as AnimationPlayer).get_animation_list().size() == 2, "同じ名前の動きは、増えない")
	check(is_equal_approx(replaced[t_hip].origin.x, 0.2 * 1.0), "同じ名前の動きは、新しい内容に置き換わる (設定を変えて付け直すと、結果が変わる)")

	# エラー: 骨が足りない対応表、腰が対応にない対応表
	var broken := CharacterRetarget.bake_all(s_sk, source.player, t_sk, target.player, {"bones": {"t_hip": "s_hip", "t_nothing": "s_chest"}, "hip": "t_hip"}, ["raise"])
	check(broken.error != "" and broken.baked.is_empty(), "骨が足りない対応表は、エラー (壊れず、何も作らない)")
	var no_hip := CharacterRetarget.bake_all(s_sk, source.player, t_sk, target.player, {"bones": {"t_chest": "s_chest"}, "hip": "t_hip"}, ["raise"])
	check(no_hip.error != "", "腰が対応にない対応表は、エラー")

	# 元と先が、同じ向きのレスト: 向きを揃える回転は、なし (元の動きが、そのまま移る)
	var same := _rig()
	var same_sk: Skeleton3D = same.skeleton
	var q_root := _bone(same_sk, "s_root", -1, Transform3D.IDENTITY)
	var q_hip := _bone(same_sk, "s_hip", q_root, Transform3D(Basis.IDENTITY, Vector3(0, 1, 0)))
	var q_chest := _bone(same_sk, "s_chest", q_hip, Transform3D(Basis.IDENTITY, Vector3(0, 0.5, 0)))
	var q_arm := _bone(same_sk, "s_arm", q_chest, Transform3D(_basis_y_to(Vector3.RIGHT), Vector3(0.5, 0.3, 0)))
	CharacterRetarget.bake_all(s_sk, source.player, same_sk, same.player, {"bones": {"s_hip": "s_hip", "s_chest": "s_chest", "s_arm": "s_arm"}, "hip": "s_hip"}, ["raise"])
	var same_pose := CharacterRetarget.pose_at(same_sk, (same.player as AnimationPlayer).get_animation("raise"), 1.0)
	var source_pose := CharacterRetarget.pose_at(s_sk, raise, 1.0)
	check(_near(same_pose[q_arm].basis.y, source_pose[s_arm].basis.y) and _near(same_pose[q_arm].origin, source_pose[s_arm].origin), "同じ骨格への付け替えは、元の姿勢をそのまま再現する (腕の向きと位置)")

	# ============ KayKit → KayKit (実データ。41 本の骨) ============
	var kay_a := (load(KAYKIT) as PackedScene).instantiate() as Node3D
	var kay_b := (load(KAYKIT) as PackedScene).instantiate() as Node3D
	root.add_child(kay_a)
	root.add_child(kay_b)
	var sk_a := kay_a.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var sk_b := kay_b.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var player_a := kay_a.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	var player_b := kay_b.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	var identity := {"bones": {}, "hip": "hips"}
	for bone in ["hips", "chest", "head", "upperarm.l", "lowerarm.l", "hand.l", "upperarm.r", "lowerarm.r", "hand.r", "upperleg.l", "lowerleg.l", "foot.l", "upperleg.r", "lowerleg.r", "foot.r"]:
		identity.bones[bone] = bone
	var names := ["Walking_A", "Running_A", "1H_Melee_Attack_Slice_Diagonal", "Death_A", "Dodge_Left"]
	var kay_result := CharacterRetarget.bake_all(sk_a, player_a, sk_b, player_b, identity, names)
	check(kay_result.error == "" and kay_result.baked.size() == names.size(), "KayKit → KayKit: 全ての動きを付け替えた")
	var worst_angle := 0.0
	var worst_position := 0.0
	for name: String in names:
		var original := player_a.get_animation(name)
		var rebuilt := player_b.get_animation(name)
		for fraction in [0.0, 0.25, 0.5, 0.75, 1.0]:
			var t: float = original.length * fraction
			var source_frame := CharacterRetarget.pose_at(sk_a, original, t)
			var rebuilt_frame := CharacterRetarget.pose_at(sk_b, rebuilt, t)
			for bone: String in identity.bones:
				var i := sk_a.find_bone(bone)
				worst_angle = maxf(worst_angle, rad_to_deg((source_frame[i].basis.orthonormalized().get_rotation_quaternion().inverse() * rebuilt_frame[i].basis.orthonormalized().get_rotation_quaternion()).get_angle()))
			var hip := sk_a.find_bone("hips")
			worst_position = maxf(worst_position, source_frame[hip].origin.distance_to(rebuilt_frame[hip].origin))
	check(worst_angle < 0.5, "KayKit → KayKit: 付け替えた動きが、元の姿勢を再現する (骨の向きのずれの最大 %.3f°)" % worst_angle)
	check(worst_position < 0.001, "KayKit → KayKit: 腰の位置も、再現する (ずれの最大 %.5f m)" % worst_position)
	for node: Node in [kay_a, kay_b]:
		node.free()

	# ============ 剣を握る手の補正 ============
	var grip := CharacterRetarget.grip_basis(Vector3(0, 0, 1), Vector3(0, -1, 0), Basis.IDENTITY)
	check(_near(grip * Vector3(0, -1, 0), Vector3(0, 0, 1), 0.0001), "手の補正: 先の刃 (下向き) が、元の刃 (前向き) の向きになる")
	var fixed := CharacterRetarget.grip_basis(Vector3(0, 0, 1), Vector3(0, -1, 0), Basis(Vector3.BACK, PI / 2.0))
	check(_near(fixed * (Basis(Vector3.BACK, PI / 2.0) * Vector3(0, -1, 0)), Vector3(0, 0, 1), 0.0001), "手の補正: 手の向きを揃えた (fix) あとの刃の向きで、考える")
	check(CharacterRetarget.grip_basis(Vector3.ZERO, Vector3(0, -1, 0), Basis.IDENTITY) == Basis.IDENTITY, "手の補正: 元の刃の向きが分からない時は、補正なし")
	var opposite := CharacterRetarget.grip_basis(Vector3(0, 0, 1), Vector3(0, 0, -1), Basis.IDENTITY)
	check(_near(opposite * Vector3(0, 0, -1), Vector3(0, 0, 1), 0.0001), "手の補正: 真逆の向きでも、壊れず、正しく回る")
	var opposite_x := CharacterRetarget.grip_basis(Vector3(1, 0, 0), Vector3(-1, 0, 0), Basis.IDENTITY)
	check(_near(opposite_x * Vector3(-1, 0, 0), Vector3(1, 0, 0), 0.0001), "手の補正: 真逆の向き (x 軸) でも、正しく回る")
	var vertices := PackedVector3Array([Vector3(0, 0, 0.1), Vector3(0, 0, 1.0), Vector3(0.2, 0, 0.3)])
	check(_near(CharacterRetarget.blade_direction(vertices, Vector3.ZERO), Vector3(0, 0, 1)), "刃の向き: 握りから一番遠い頂点へ")
	check(CharacterRetarget.blade_direction(PackedVector3Array(), Vector3.ZERO) == Vector3.ZERO, "刃の向き: 頂点がなければ、ゼロ")

	# ============ 背の高さ、頂点の集め方 (場面の木に入っていないノードで) ============
	var tall := Node3D.new()
	var holder := Node3D.new()
	holder.scale = Vector3(1, 2, 1)
	tall.add_child(holder)
	var box := MeshInstance3D.new()
	box.name = "Body"
	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(1, 2, 1)
	box.mesh = box_mesh
	box.position = Vector3(0, 1, 0)
	holder.add_child(box)
	var prop := MeshInstance3D.new()
	prop.name = "Prop"
	var prop_mesh := BoxMesh.new()
	prop_mesh.size = Vector3(0.1, 10, 0.1)
	prop.mesh = prop_mesh
	tall.add_child(prop)
	check(is_equal_approx(CharacterRetarget.mesh_height(tall, ["Prop"]), 4.0), "背の高さ: 親の拡大も、反映する (箱 2 m × 拡大 2 = 4 m)。skip のメッシュは、数えない")
	check(CharacterRetarget.mesh_height(tall, ["Prop", "Body"]) == 0.0, "背の高さ: 数えるメッシュがなければ 0")
	var vertex_list := CharacterRetarget.vertices_in(tall, tall, "Body")
	var top := -INF
	for v in vertex_list:
		top = maxf(top, v.y)
	check(vertex_list.size() > 0 and is_equal_approx(top, 4.0), "頂点の集め方: 親の変換 (位置と拡大) を反映する")
	tall.free()

	# ============ 対応表の探し方 ============
	var probe := Skeleton3D.new()
	check(CharacterRetarget.profile_for(probe).is_empty(), "対応表: 骨がない骨格には、合わない")
	for bone: String in CharacterRetarget.WANDERER.bones:
		probe.add_bone(bone)
	check(CharacterRetarget.profile_for(probe).get("name", "") == "wanderer", "対応表: 全ての骨がある骨格には、放浪者の対応が合う")
	probe.free()
	var minion := (load(MINION) as PackedScene).instantiate() as Node3D
	root.add_child(minion)
	check(CharacterRetarget.profile_for(minion.find_children("*", "Skeleton3D", true, false)[0]).is_empty(), "対応表: 別の骨格 (骸骨) には、合わない")
	minion.free()

	# ============ CharacterModel: 手元のモデルの読み込み ============
	var parent := Node3D.new()
	parent.name = "Player"
	root.add_child(parent)
	var model_node := Node3D.new()
	parent.add_child(model_node)
	var character := CharacterModel.new()
	model_node.add_child(character)
	character.external_model_path = "/no/such/file.glb"
	check(character.load_model() and character.model != null and character.weapon != null, "存在しない場所を指定すると、既定のモデルに戻る (武器も持つ)")
	character.model.queue_free()
	character.model = null
	var other := CharacterModel.new()
	model_node.add_child(other)
	other.external_model_path = ProjectSettings.globalize_path(MINION)  # 読める GLB。ただし、骨格が、対応表に合わない
	check(other.load_model() and other.model != null and other.weapon != null, "骨格が対応表に合わないモデルを指定すると、既定のモデルに戻る")
	other.model.queue_free()
	other.model = null

	# 合う場合: KayKit の GLB を、手元のモデルとして指定する (放浪者と同じ道を通る)。対応表に、KayKit 自身の骨を足す
	CharacterRetarget.PROFILES.append(identity)
	var local_model := CharacterModel.new()
	model_node.add_child(local_model)
	local_model.external_model_path = ProjectSettings.globalize_path(KAYKIT)
	var loaded := local_model.load_model()
	check(loaded and local_model.model != null, "合う骨格の手元のモデルは、読み込める")
	check(local_model.weapon == null, "手元のモデルには、武器を持たせ直さない (モデルの中の武器を使う)")
	var all_animations := true
	for key: String in CharacterModel.ANIMATIONS:
		all_animations = all_animations and local_model.animation_player != null and local_model.animation_player.has_animation(CharacterModel.ANIMATIONS[key])
	check(all_animations, "ゲームが使う全ての動き (ANIMATIONS) が、付け替えで揃う")
	if local_model.animation_player != null:
		check(local_model.animation_player.get_animation("Idle").loop_mode == Animation.LOOP_LINEAR and local_model.animation_player.get_animation("Dodge_Left").loop_mode == Animation.LOOP_NONE, "動きの、繰り返しの設定が、状態に合う (待機は繰り返す、回避は 1 回)")
	local_model.play_state("walk")
	check(local_model.animation_player != null and local_model.animation_player.current_animation == "Walking_A", "play_state が、付け替えた動きを流す")
	CharacterRetarget.PROFILES.pop_back()
	local_model.model.queue_free()

	await process_frame
	print("\n%d 件失敗" % failures.size() if not failures.is_empty() else "\n全て成功")
	quit(1 if not failures.is_empty() else 0)
