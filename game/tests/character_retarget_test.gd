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


# 脚だけの合成骨格 (腰 → 腿 → すね → 足)。骨の y 軸は、下を向く。足首の高さ = hip_y - 2 * length。足の骨は、foot_tilt 度だけ傾く
func _leg_rig(prefix: String, length: float, hip_y: float, foot_tilt_deg: float, tilted_root := false) -> Dictionary:
	var rig := _rig()
	var sk: Skeleton3D = rig.skeleton
	# tilted_root: 腰の親 (root 骨) が、x 軸まわりに -90° 回っていて、腰が、それを打ち消す (Blender 由来の骨格に、よくある形)。腰のモデル空間の姿勢は、同じ
	var root_basis := Basis(Vector3.RIGHT, -PI / 2.0) if tilted_root else Basis.IDENTITY
	var r := _bone(sk, prefix + "root", -1, Transform3D(root_basis, Vector3.ZERO))
	var hip := _bone(sk, prefix + "hip", r, Transform3D(root_basis.inverse(), root_basis.inverse() * Vector3(0, hip_y, 0)))
	var thigh := _bone(sk, prefix + "thigh", hip, Transform3D(Basis(Vector3.RIGHT, PI), Vector3.ZERO))
	var shin := _bone(sk, prefix + "shin", thigh, Transform3D(Basis.IDENTITY, Vector3(0, length, 0)))
	var foot := _bone(sk, prefix + "foot", shin, Transform3D(Basis(Vector3.RIGHT, deg_to_rad(foot_tilt_deg)), Vector3(0, length, 0)))
	return {"rig": rig, "sk": sk, "player": rig.player, "hip": hip, "thigh": thigh, "shin": shin, "foot": foot}


# 位置と回転の、2 つのキー (t = 0、1) の動き。rotations: {骨の名前: [t0 の回転 (Basis), t1 の回転 (Basis)]}。hip: 腰の名前、hip_positions: [t0, t1]
func _two_key(rotations: Dictionary, hip: String, hip_positions: Array) -> Animation:
	var animation := Animation.new()
	animation.length = 1.0
	for bone: String in rotations:
		var t := animation.add_track(Animation.TYPE_ROTATION_3D)
		animation.track_set_path(t, NodePath("Skeleton3D:" + bone))
		animation.rotation_track_insert_key(t, 0.0, (rotations[bone][0] as Basis).get_rotation_quaternion())
		animation.rotation_track_insert_key(t, 1.0, (rotations[bone][1] as Basis).get_rotation_quaternion())
	var p := animation.add_track(Animation.TYPE_POSITION_3D)
	animation.track_set_path(p, NodePath("Skeleton3D:" + hip))
	animation.position_track_insert_key(p, 0.0, hip_positions[0])
	animation.position_track_insert_key(p, 1.0, hip_positions[1])
	return animation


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

	# ============ 脚: 足を地面につけたまま膝を曲げる、足の向きを揃えない、沈み止め ============
	# 元: 脚の長さ 0.5 + 0.5、腰の高さ 1.1 (足首 0.1)、足の傾き 46°。先: 脚 1.1 + 1.1、腰 2.3 (足首 0.1)、足の傾き 21°
	var leg_source := _leg_rig("s_", 0.5, 1.1, 46.0)
	var leg_target := _leg_rig("t_", 1.1, 2.3, 21.0)
	var thigh_rest := Basis(Vector3.RIGHT, PI)
	# しゃがむ: 腿を前へ 60°、すねを後ろへ 60° (膝が前へ出る)。足首は、腰の真下のまま。腰が 0.5 下がる (足首の高さは、変わらない)
	var crouch := _two_key({
		"s_thigh": [thigh_rest, Basis(Vector3.RIGHT, deg_to_rad(-60.0)) * thigh_rest],
		"s_shin": [Basis.IDENTITY, Basis(Vector3.RIGHT, deg_to_rad(120.0))],
	}, "s_hip", [Vector3(0, 1.1, 0), Vector3(0, 0.6, 0)])
	# 腰だけ 0.6 下がる (脚は、まっすぐのまま): 元でも、足は埋まる動き
	var dip := _two_key({}, "s_hip", [Vector3(0, 1.1, 0), Vector3(0, 0.5, 0)])
	# 腰だけ 0.2 上がる (跳ぶ): 足は、浮く
	var rise := _two_key({}, "s_hip", [Vector3(0, 1.1, 0), Vector3(0, 1.3, 0)])
	var leg_library := AnimationLibrary.new()
	leg_library.add_animation("crouch", crouch)
	leg_library.add_animation("dip", dip)
	leg_library.add_animation("rise", rise)
	(leg_source.player as AnimationPlayer).add_animation_library("", leg_library)
	var leg_bones := {"t_hip": "s_hip", "t_thigh": "s_thigh", "t_shin": "s_shin", "t_foot": "s_foot"}
	var stance_profile := {"bones": leg_bones, "hip": "t_hip", "stance": "t_foot", "keep_rest": ["t_foot"]}
	var leg_result := CharacterRetarget.bake_all(leg_source.sk, leg_source.player, leg_target.sk, leg_target.player, stance_profile, ["crouch"])
	check(leg_result.error == "", "脚の付け替えが成功する")
	var crouched := CharacterRetarget.pose_at(leg_target.sk, (leg_target.player as AnimationPlayer).get_animation("crouch"), 1.0)
	check(absf(crouched[leg_target.foot].origin.y - 0.1) < 0.01, "足を地面につけたまま膝を曲げても、足首の高さは変わらない (腰の縦の拡大は、腰から足首までの脚の長さの比。足首 %.3f)" % crouched[leg_target.foot].origin.y)
	var rest_pose := CharacterRetarget.pose_at(leg_target.sk, (leg_target.player as AnimationPlayer).get_animation("crouch"), 0.0)
	var target_foot_rest := CharacterRetarget.rest_globals(leg_target.sk)[leg_target.foot].basis.orthonormalized().y
	check(_near(rest_pose[leg_target.foot].basis.orthonormalized().y, target_foot_rest, 0.001), "足の向きは、元に揃えず、先自身のレストのまま (足先が、地面に刺さらない)")

	# 沈み止め (sole): 足裏が地面より下に沈むコマは、腰を持ち上げる。浮く側は、触らない
	var ground_profile := stance_profile.duplicate(true)
	ground_profile["sole"] = {"feet": ["t_foot"], "points": [Vector3(0, 0, -0.07), Vector3(0, 0, 0.2)]}
	CharacterRetarget.bake_all(leg_source.sk, leg_source.player, leg_target.sk, leg_target.player, ground_profile, ["dip", "rise"])
	var dipped := CharacterRetarget.pose_at(leg_target.sk, (leg_target.player as AnimationPlayer).get_animation("dip"), 1.0)
	check(absf(dipped[leg_target.foot].origin.y - 0.1) < 0.001, "沈み止め: 腰が下がって足が埋まるコマは、腰を持ち上げて、足を地面に戻す (足首 %.3f)" % dipped[leg_target.foot].origin.y)
	var rose := CharacterRetarget.pose_at(leg_target.sk, (leg_target.player as AnimationPlayer).get_animation("rise"), 1.0)
	check(absf(rose[leg_target.foot].origin.y - (0.1 + 0.2 * 2.2)) < 0.001, "沈み止め: 浮く側 (跳ぶ) には、触らない (足首は、拡大した分だけ上がる。%.3f)" % rose[leg_target.foot].origin.y)
	var dip_start := CharacterRetarget.pose_at(leg_target.sk, (leg_target.player as AnimationPlayer).get_animation("dip"), 0.0)
	check(absf(dip_start[leg_target.foot].origin.y - 0.1) < 0.001, "沈み止め: 沈まないコマは、そのまま (レストの足首)")

	# 腰の親の骨が回転している骨格 (root 骨が x 軸まわりに -90°): 腰の移動と持ち上げは、モデル空間で、同じ結果になる
	var rooted := _leg_rig("t_", 1.1, 2.3, 21.0, true)
	CharacterRetarget.bake_all(leg_source.sk, leg_source.player, rooted.sk, rooted.player, stance_profile, ["crouch"])
	CharacterRetarget.bake_all(leg_source.sk, leg_source.player, rooted.sk, rooted.player, ground_profile, ["dip", "rise"])
	var tilted_crouch := CharacterRetarget.pose_at(rooted.sk, (rooted.player as AnimationPlayer).get_animation("crouch"), 1.0)
	var tilted_dip := CharacterRetarget.pose_at(rooted.sk, (rooted.player as AnimationPlayer).get_animation("dip"), 1.0)
	var tilted_rise := CharacterRetarget.pose_at(rooted.sk, (rooted.player as AnimationPlayer).get_animation("rise"), 1.0)
	check(absf(tilted_crouch[rooted.foot].origin.y - 0.1) < 0.01 and absf(tilted_crouch[rooted.foot].origin.x) < 0.001 and absf(tilted_crouch[rooted.foot].origin.z) < 0.001, "親の骨が回転していても、腰の縦の移動が、モデル空間の縦になる (足首 %.3f)" % tilted_crouch[rooted.foot].origin.y)
	check(absf(tilted_dip[rooted.foot].origin.y - 0.1) < 0.001 and absf(tilted_dip[rooted.foot].origin.x) < 0.001 and absf(tilted_dip[rooted.foot].origin.z) < 0.001, "親の骨が回転していても、沈み止めの持ち上げが、モデル空間の縦になる (足首 %.3f。横にずれない)" % tilted_dip[rooted.foot].origin.y)
	check(absf(tilted_rise[rooted.foot].origin.y - (0.1 + 0.2 * 2.2)) < 0.001, "親の骨が回転していても、浮く側は、触らない (足首 %.3f)" % tilted_rise[rooted.foot].origin.y)

	# ============ KayKit → KayKit (実データ。41 本の骨) ============
	var kay_a := (load(KAYKIT) as PackedScene).instantiate() as Node3D
	var kay_b := (load(KAYKIT) as PackedScene).instantiate() as Node3D
	root.add_child(kay_a)
	root.add_child(kay_b)
	var sk_a := kay_a.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var sk_b := kay_b.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var player_a := kay_a.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	var player_b := kay_b.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	# 同じ PackedScene から作ったノードは、アニメーションのライブラリ (資源) を共有する。出力側 (kay_b) は、空の別のライブラリにして、
	# 元 (kay_a) が、焼き込みで書き換わらないようにする (同じ資源を比べると、何を作っても成功してしまう)
	check(player_a.get_animation_library("") == player_b.get_animation_library(""), "(確認) 何もしないと、2 つのインスタンスは、ライブラリを共有する (資源の共有)")
	player_b.remove_animation_library("")
	player_b.add_animation_library("", AnimationLibrary.new())
	var identity := {"bones": {}, "hip": "hips"}
	for bone in ["hips", "chest", "head", "upperarm.l", "lowerarm.l", "hand.l", "upperarm.r", "lowerarm.r", "hand.r", "upperleg.l", "lowerleg.l", "foot.l", "upperleg.r", "lowerleg.r", "foot.r"]:
		identity.bones[bone] = bone
	var names := ["Walking_A", "Running_A", "1H_Melee_Attack_Slice_Diagonal", "Death_A", "Dodge_Left"]
	var kay_result := CharacterRetarget.bake_all(sk_a, player_a, sk_b, player_b, identity, names)
	check(kay_result.error == "" and kay_result.baked.size() == names.size(), "KayKit → KayKit: 全ての動きを付け替えた")
	var separate := true
	for name: String in names:
		separate = separate and player_a.get_animation(name) != player_b.get_animation(name)
	check(separate, "KayKit → KayKit: 比べる動きは、別の資源 (元は、書き換わっていない)")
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
				worst_angle = maxf(worst_angle, rad_to_deg(source_frame[i].basis.orthonormalized().get_rotation_quaternion().angle_to(rebuilt_frame[i].basis.orthonormalized().get_rotation_quaternion())))  # angle_to: 符号が逆 (同じ回転) でも、正しい角度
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
	# 刃のひねり (刃の平らな面の向き)。元: 刃は +z、平らな面の法線は y (薄いのは y)。先: 刃は -y、薄いのは x (幅は z)
	var source_blade_vertices := PackedVector3Array()
	for x in [-0.05, 0.05]:
		for y in [-0.005, 0.005]:
			for z in [0.0, 1.0]:
				source_blade_vertices.append(Vector3(x, y, z))
	var target_blade_vertices := PackedVector3Array()
	for x in [-0.005, 0.005]:
		for z in [-0.05, 0.05]:
			for y in [0.0, -1.0]:
				target_blade_vertices.append(Vector3(x, y, z))
	var source_normal := CharacterRetarget.flat_normal(source_blade_vertices, Vector3(0, 0, 1))
	var target_normal := CharacterRetarget.flat_normal(target_blade_vertices, Vector3(0, -1, 0))
	check(absf(source_normal.dot(Vector3.UP)) > 0.999 and absf(target_normal.dot(Vector3.RIGHT)) > 0.999, "刃の平らな面の法線: 刃に垂直な平面で、一番薄い方向 (表裏は問わない)")
	check(CharacterRetarget.flat_normal(PackedVector3Array([Vector3.ZERO, Vector3.ONE]), Vector3(0, 0, 1)) == Vector3.ZERO, "刃の平らな面の法線: 頂点が少なければ、ゼロ")
	var twisted := CharacterRetarget.grip_basis(Vector3(0, 0, 1), Vector3(0, -1, 0), Basis.IDENTITY, source_normal, target_normal)
	check(_near(twisted * Vector3(0, -1, 0), Vector3(0, 0, 1), 0.0001), "ひねりの補正でも、刃の向きは、元と同じ")
	check(absf((twisted * target_normal).dot(Vector3.UP)) > 0.999, "ひねりの補正: 刃の平らな面の向きも、元と同じになる (刃が、寝ない)")
	# 法線の表裏は、決まらない (刃は、表裏が同じ形)。どちらを渡しても、小さい方の回転で、平らな面が揃う (刃を、ひっくり返さない)
	var swing_only := CharacterRetarget.grip_basis(Vector3(0, 0, 1), Vector3(0, -1, 0), Basis.IDENTITY)
	var tilted := Vector3(cos(deg_to_rad(30.0)), 0.0, sin(deg_to_rad(30.0)))  # 先の法線を 30° 傾ける (ちょうど 90° の境目を、避ける)
	var small_both := true
	var aligned_both := true
	for flip in [1.0, -1.0]:
		var flipped := CharacterRetarget.grip_basis(Vector3(0, 0, 1), Vector3(0, -1, 0), Basis.IDENTITY, source_normal * flip, tilted)
		var extra_angle := (flipped * swing_only.inverse()).get_rotation_quaternion().get_angle()
		small_both = small_both and rad_to_deg(extra_angle) <= 90.01
		aligned_both = aligned_both and absf((flipped * tilted).dot(source_normal)) > 0.999
	check(small_both and aligned_both, "ひねりの補正: 元の法線の表裏が逆でも、平らな面が揃い、追加の回転は 90° 以下 (刃を、ひっくり返さない)")
	var untwisted := CharacterRetarget.grip_basis(Vector3(0, 0, 1), Vector3(0, -1, 0), Basis.IDENTITY)
	check(absf((untwisted * target_normal).dot(Vector3.UP)) < 0.5, "(確認) 法線を渡さなければ、刃は、ひねりがずれたまま (補正の効果を、見分けられる)")
	# 断面が等方 (丸い、四角い) で、薄い方向がない刃: 法線はゼロ (ひねりを、任意の向きに補正しない)
	var round_blade := PackedVector3Array()
	for x in [-0.05, 0.05]:
		for y in [-0.05, 0.05]:
			for z in [0.0, 1.0]:
				round_blade.append(Vector3(x, y, z))
	check(CharacterRetarget.flat_normal(round_blade, Vector3(0, 0, 1)) == Vector3.ZERO, "刃の平らな面の法線: 断面が等方なら、ゼロ (薄い方向がない)")
	var round_twist := CharacterRetarget.grip_basis(Vector3(0, 0, 1), Vector3(0, -1, 0), Basis.IDENTITY, source_normal, CharacterRetarget.flat_normal(round_blade, Vector3(0, 0, 1)))
	check(round_twist == CharacterRetarget.grip_basis(Vector3(0, 0, 1), Vector3(0, -1, 0), Basis.IDENTITY), "ひねりの補正: 法線がゼロなら、ひねりは補正しない (刃の向きだけ揃える)")
	# 向きの回転: ゼロのベクトルは補正なし。任意の軸の真逆でも、正しく回る
	check(CharacterRetarget._rotation_between(Vector3.ZERO, Vector3.UP) == Basis.IDENTITY and CharacterRetarget._rotation_between(Vector3.UP, Vector3.ZERO) == Basis.IDENTITY, "向きの回転: ゼロのベクトルは、補正なし (壊れない)")
	var opposite_all := true
	for axis in [Vector3.RIGHT, Vector3.UP, Vector3.BACK, Vector3(1, 1, 0).normalized()]:
		opposite_all = opposite_all and _near(CharacterRetarget._rotation_between(axis, -axis) * axis, -axis, 0.0001)
	check(opposite_all, "向きの回転: 真逆の向きは、どの軸でも、正しく回る")
	# 手首の曲げの頭打ち: 刃と腕の間の角度より大きくは曲げない
	var clamp_arm := Vector3(-sin(deg_to_rad(30.0)), 0, cos(deg_to_rad(30.0)))
	check(_near(CharacterRetarget.grip_pitch(90.0, Vector3(0, 0, 1), clamp_arm) * Vector3(0, 0, 1), clamp_arm, 0.0001), "手首の曲げ: 刃と腕の間 (30°) より大きく指定しても、腕の向きで止まる (通り越さない)")
	check(_near(CharacterRetarget.grip_pitch(120.0, Vector3(0, 0, 1), Vector3(-1, 0, 0)) * Vector3(0, 0, 1), Vector3(-1, 0, 0), 0.0001), "手首の曲げ: 刃と腕が直角で 120° を指定しても、腕の向き (90°) で止まる")
	# 手首の曲げ: 刃 (前 = +z) を、前腕の延長 (肘から手へ。右手は -x) へ近づける。腕の軸まわりに回す (前腕のひねり) のではない
	var blade_forward := Vector3(0, 0, 1)
	var forearm_right := Vector3(-1, 0, 0)
	var bent := CharacterRetarget.grip_pitch(45.0, blade_forward, forearm_right)
	check(_near(bent * blade_forward, Vector3(-sin(deg_to_rad(45.0)), 0, cos(deg_to_rad(45.0))), 0.0001), "手首の曲げ: 刃が、前腕の延長の向きへ、指定した角度だけ近づく")
	check(_near(bent * forearm_right.cross(blade_forward).normalized(), forearm_right.cross(blade_forward).normalized(), 0.0001), "手首の曲げ: 刃と腕の両方に垂直な軸まわりの回転 (その軸は、動かない)")
	check(CharacterRetarget.grip_pitch(0.0, blade_forward, forearm_right) == Basis.IDENTITY, "手首の曲げ: 0 度は、補正なし")
	check(CharacterRetarget.grip_pitch(45.0, blade_forward, blade_forward) == Basis.IDENTITY, "手首の曲げ: 刃と腕が平行なら、軸が決まらないので、補正なし (壊れない)")
	var forearm_left := Vector3(1, 0, 0)
	check(_near(CharacterRetarget.grip_pitch(45.0, blade_forward, forearm_left) * blade_forward, Vector3(sin(deg_to_rad(45.0)), 0, cos(deg_to_rad(45.0))), 0.0001), "手首の曲げ: 腕の向きが逆 (左手) でも、前腕の延長へ近づく")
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
	check(is_equal_approx(local_model.last_horizontal_scale, 1.0), "腰の水平の移動の倍率: 先 (KayKit) も、同じ倍率で拡大縮小されるので、打ち消す (元と先が同じモデルなら 1。%.3f)" % local_model.last_horizontal_scale)
	check(is_equal_approx(CharacterModel.horizontal_scale_for(0.9, 0.45), 2.0) and is_equal_approx(CharacterModel.horizontal_scale_for(0.8, 0.0), 0.8), "腰の水平の移動の倍率: 元の倍率 ÷ 先の倍率 (先の倍率が 0 なら、元のまま)")
	local_model.play_state("walk")
	check(local_model.animation_player != null and local_model.animation_player.current_animation == "Walking_A", "play_state が、付け替えた動きを流す")
	CharacterRetarget.PROFILES.pop_back()
	local_model.model.queue_free()

	# ============ 起動の引数 --player-model= ============
	check(CharacterModel.path_from_args(PackedStringArray()) == "" and CharacterModel.path_from_args(PackedStringArray(["--world=/x.glb"])) == "", "引数: --player-model= がなければ、空")
	check(CharacterModel.path_from_args(PackedStringArray(["--world=/x.glb", "--player-model=/a b/c=d.glb"])) == "/a b/c=d.glb", "引数: 値に、空白や = を含んでもよい (他の引数と並んでいても)")
	check(CharacterModel.path_from_args(PackedStringArray(["--player-model="])) == "", "引数: 値が空なら、空")
	check(CharacterModel.path_from_args(PackedStringArray(["--player-model=/first.glb", "--player-model=/second.glb"])) == "/first.glb", "引数: 複数あれば、最初のもの")

	# ============ 読み込みの失敗の経路: 壊れた GLB、骨格がない GLB、骨格が合わない GLB (作ったノードを、全て解放する) ============
	var fixtures := ProjectSettings.globalize_path("user://character_retarget_test")
	DirAccess.make_dir_recursive_absolute(fixtures)
	var corrupt := fixtures + "/corrupt.glb"
	var corrupt_file := FileAccess.open(corrupt, FileAccess.WRITE)
	corrupt_file.store_string("これは GLB ではありません")
	corrupt_file.close()
	var plain := Node3D.new()
	var plain_box := MeshInstance3D.new()
	plain_box.mesh = BoxMesh.new()
	plain.add_child(plain_box)
	var plain_state := GLTFState.new()
	var plain_document := GLTFDocument.new()
	plain_document.append_from_scene(plain, plain_state)
	var no_skeleton := fixtures + "/no_skeleton.glb"
	plain_document.write_to_filesystem(plain_state, no_skeleton)
	plain.free()
	for failing: Array in [["壊れた GLB", corrupt], ["骨格がない GLB", no_skeleton], ["骨格が対応表に合わない GLB", ProjectSettings.globalize_path(MINION)]]:
		var failing_model := CharacterModel.new()
		model_node.add_child(failing_model)
		var orphans_before: float = Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
		var loaded_failing: bool = failing_model._load_external(failing[1])
		var orphans_after: float = Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
		check(not loaded_failing and failing_model.model == null and orphans_after == orphans_before, "%s: 失敗して、model は空のまま、作ったノードも残らない (孤立ノード %d → %d)" % [failing[0], int(orphans_before), int(orphans_after)])
		failing_model.queue_free()
	DirAccess.remove_absolute(corrupt)
	DirAccess.remove_absolute(no_skeleton)

	await process_frame
	print("\n%d 件失敗" % failures.size() if not failures.is_empty() else "\n全て成功")
	quit(1 if not failures.is_empty() else 0)
